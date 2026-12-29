import Foundation

/// Why a file couldn't be moved or deleted, in plain Portuguese. The system's
/// own text repeats the file name and usually comes in English.
enum RemovalReason {
    static func text(_ error: Error, url: URL) -> String {
        let locked = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable ?? false
        if locked { return "está bloqueado. No Finder, abra Obter Informações e desmarque Bloqueado." }

        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if underlying?.domain == NSPOSIXErrorDomain, underlying?.code == Int(EBUSY) { return "está em uso por algum app." }
        guard error.domain == NSCocoaErrorDomain else { return error.localizedDescription }
        switch error.code {
        case NSFileWriteNoPermissionError, NSFileReadNoPermissionError:
            return "o macOS não deu permissão (é de outro usuário, do sistema ou está protegido)."
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
            return "não existe mais."
        case NSFileWriteVolumeReadOnlyError:
            return "o disco só permite leitura."
        case NSFileWriteOutOfSpaceError:
            return "não há espaço no destino."
        case NSFileWriteFileExistsError:
            return "já existe um item com esse nome no destino."
        default:
            return error.localizedDescription
        }
    }
}
