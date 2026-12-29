import Foundation
import AppKit

enum EjectOutcome: Equatable {
    /// `stillMounted`: other volumes of the same physical disk, which can't
    /// be unplugged until they're ejected too.
    case ejected(stillMounted: [String])
    case failed(String)
}

actor DisksScanner {

    func scan() async -> [DiskVolume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey]
        guard let urls = FS.fm.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }

        let volumes = urls.compactMap { url -> DiskVolume? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let isStartup = url.path == "/"
            // Not reported at all for disk images and network disks.
            let isInternal = values.volumeIsInternal ?? isStartup
            let isRemovable = values.volumeIsRemovable ?? false
            return DiskVolume(
                url: url,
                name: values.volumeName ?? url.lastPathComponent,
                space: DiskSpace.read(url) ?? DiskSpace(total: 0, freeNow: 0, forImportantUse: nil),
                isRemovable: isRemovable,
                isInternal: isInternal,
                canEject: !isStartup && (!isInternal || isRemovable || values.volumeIsEjectable ?? false)
            )
        }
        // The startup disk first: it's the one Início shows.
        return volumes.filter { $0.url.path == "/" } + volumes.filter { $0.url.path != "/" }
    }

    // MARK: - Ejecting

    /// Blocks while macOS writes what's pending to the disk, so it runs in
    /// its own task instead of holding up this actor.
    nonisolated func eject(_ volume: DiskVolume) async -> EjectOutcome {
        await Task.detached {
            let disk = Self.device(of: volume.url).flatMap(Self.wholeDisk)
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
                return .ejected(stillMounted: Self.volumeNames(onDisk: disk))
            } catch {
                let users = Self.processesUsing(volume.url.path)
                return .failed(Self.ejectFailure(error as NSError, users: users))
            }
        }.value
    }

    static func ejectFailure(_ error: NSError, users: [String]) -> String {
        if !users.isEmpty {
            return L("Está em uso por: \(users.joined(separator: ", ")). Feche e tente de novo.")
        }
        // fBsyErr, all that NSWorkspace says when something is in use.
        if error.domain == NSOSStatusErrorDomain && error.code == -47 {
            return L("Algum app ou arquivo aberto ainda usa este disco. Feche o que estiver aberto nele e tente de novo.")
        }
        return error.localizedDescription
    }

    private static func device(of volume: URL) -> String? {
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { return nil }
        return withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// "/dev/disk4s1" → "disk4"
    static func wholeDisk(_ device: String) -> String? {
        guard let range = device.range(of: #"^/dev/disk\d+"#, options: .regularExpression) else { return nil }
        return String(device[range].dropFirst("/dev/".count))
    }

    private static func volumeNames(onDisk disk: String?) -> [String] {
        guard let disk else { return [] }
        return (FS.fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .filter { device(of: $0).flatMap(wholeDisk) == disk }
            .map(\.lastPathComponent)
    }

    /// Who has files open on the disk, by app name. Gives up after a few
    /// seconds: it's only there to explain a failure.
    private static func processesUsing(_ mount: String, timeLimit: TimeInterval = 4) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-w", "+c", "0", "-F", "pc", "+f", "--", mount]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit) {
            if process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let names = parseLsof(String(decoding: data, as: UTF8.self)).map { pid, command in
            NSRunningApplication(processIdentifier: pid)?.localizedName ?? command
        }
        return Array(Set(names)).sorted()
    }

    /// `lsof -F pc`: a "p<pid>" line, then "c<command>", then the files.
    static func parseLsof(_ output: String) -> [(pid: Int32, command: String)] {
        var result: [(pid: Int32, command: String)] = []
        var pid: Int32?
        for line in output.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) }
            else if line.first == "c", let current = pid { result.append((current, String(line.dropFirst()))); pid = nil }
        }
        return result
    }
}
