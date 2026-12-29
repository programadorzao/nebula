import Foundation

/// Everything "Salvar" writes to disk as root, built as plain text so it can
/// be checked without installing anything.
///
/// Only fixed keywords, numbers and dates reach these files or the shell:
/// nothing the user typed does.
enum PowerScripts {
    /// The paths the scripts use. Always `.system` for real; the checks build
    /// a copy that points at a temp folder and at stand-in commands. They are
    /// written into the text instead of read from the environment, so nobody
    /// can redirect the root copy.
    struct Paths {
        var dir = "/Library/Nebula"
        var daemons = "/Library/LaunchDaemons"
        var pmset = "/usr/bin/pmset"
        var caffeinate = "/usr/bin/caffeinate"
        var launchctl = "/bin/launchctl"
        var sudo = "/usr/bin/sudo"
        var consoleUser = "/usr/bin/stat -f %Su /dev/console"

        static let system = Paths()
    }

    static let renewLabel = "local.nebula.power-renew"
    static let wakeLabel = "local.nebula.power-wake"

    /// Days of events kept in the system; the daemon tops them up daily.
    static let eventHorizon = 45
    static let stayAwakeMinutes = 15
    static var stayAwakeSeconds: Int { stayAwakeMinutes * 60 }

    /// `-u` declares user activity, which is what turns the display on.
    /// The app looks for exactly this command to find the running session.
    static func stayAwakeCommand(_ paths: Paths = .system) -> [String] {
        [paths.caffeinate, "-u", "-d", "-i", "-t", String(stayAwakeSeconds)]
    }

    // MARK: - Data files

    /// Rules that can go to the system.
    static func active(_ rules: [PowerScheduleRule]) -> [PowerScheduleRule] {
        rules.filter { $0.enabled && !$0.days.isEmpty && (0..<24 * 60).contains($0.minutes) }
    }

    /// One line per rule: keyword, zero-padded time, day letters.
    static func rulesFile(_ rules: [PowerScheduleRule]) -> String {
        active(rules).map { rule in
            let letters = Weekday.allCases.filter { rule.days.contains($0) }.map(\.pmsetLetter).joined()
            return "\(rule.kind.pmsetKeyword) \(rule.timeText) \(letters)\n"
        }.joined()
    }

    /// One yyyy-MM-dd per line.
    static func skipsFile(_ skips: PowerSkipOptions, today: CalendarDay) -> String {
        skips.dates(from: today).map { $0.text + "\n" }.joined()
    }

    // MARK: - Scripts

    /// Cancels the app's own events and creates the next days again, leaving
    /// out the skipped dates. Events are tagged with the owner, so nobody
    /// else's are touched.
    ///
    /// launchd passes "auto": it also runs this as soon as the job is loaded,
    /// right after Salvar already ran it, and that second run has nothing to do.
    static func renewScript(_ paths: Paths = .system) -> String {
        #"""
        #!/bin/bash
        OWNER=\#(PowerScheduleManager.owner)
        RULES='\#(paths.dir)/power-rules.txt'
        SKIPS='\#(paths.dir)/power-skips.txt'
        STAMP='\#(paths.dir)/last-renew'
        HORIZON=\#(eventHorizon)
        PM='\#(paths.pmset)'
        LETTERS=MTWRFSU

        now=$(/bin/date +%s)
        if [ "$1" = auto ] && [ -f "$STAMP" ]; then
          age=$((now - $(/usr/bin/stat -f %m "$STAMP")))
          if [ "$age" -ge 0 ] && [ "$age" -lt 600 ]; then exit 0; fi
        fi

        "$PM" -g sched | /usr/bin/grep "by '$OWNER'" | while read -r _ type _ date time _; do
          [ "$type" = wakepoweron ] && type=wakeorpoweron
          "$PM" schedule cancel "$type" "${date:0:6}${date:8:2} $time" "$OWNER" >/dev/null 2>&1
        done

        [ -f "$RULES" ] || exit 0
        for i in $(/usr/bin/seq 0 $HORIZON); do
          read -r dow iso short <<< "$(/bin/date -v+${i}d "+%u %Y-%m-%d %m/%d/%y")"
          if [ -f "$SKIPS" ] && /usr/bin/grep -qxF "$iso" "$SKIPS"; then continue; fi
          letter=${LETTERS:$((dow-1)):1}
          while read -r kind hhmm days; do
            [ -z "$kind" ] && continue
            case "$days" in *"$letter"*) ;; *) continue ;; esac
            when="$short $hhmm:00"
            target=$(/bin/date -j -f "%m/%d/%y %H:%M:%S" "$when" +%s)
            [ "$target" -le $((now + 60)) ] && continue
            "$PM" schedule "$kind" "$when" "$OWNER" >/dev/null 2>&1
          done < "$RULES"
        done
        /usr/bin/touch "$STAMP"
        exit 0
        """# + "\n"
    }

    /// A scheduled pmset wake is a "dark wake" as far as macOS is concerned:
    /// nobody touched anything, so the display stays off and the Mac goes
    /// back to sleep within seconds. This keeps it awake with the screen on.
    ///
    /// It runs as whoever is logged in, so the app (same user) can show it
    /// and end it. At the login window nobody is, and it runs as root.
    static func wakeScript(_ paths: Paths = .system) -> String {
        let stay = stayAwakeCommand(paths).map { "'\($0)'" }.joined(separator: " ")
        return #"""
        #!/bin/bash
        export LC_ALL=C
        SKIPS='\#(paths.dir)/power-skips.txt'
        if [ -f "$SKIPS" ] && /usr/bin/grep -qxF "$(/bin/date +%Y-%m-%d)" "$SKIPS"; then exit 0; fi

        user=$(\#(paths.consoleUser))
        if [[ "$user" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]]; then
          uid=$(/usr/bin/id -u "$user" 2>/dev/null)
          if [[ "$uid" =~ ^[0-9]+$ ]] && [ "$uid" -ge 500 ]; then
            '\#(paths.launchctl)' asuser "$uid" '\#(paths.sudo)' -n -u "$user" \#(stay)
            status=$?
            # Ended normally, by a signal (Encerrar in the app) or after a
            # while: done. Otherwise it never started, and staying awake
            # matters more than being able to end it from the app.
            if [ $status -eq 0 ] || [ $status -ge 128 ] || [ $SECONDS -ge 5 ]; then exit 0; fi
          fi
        fi
        exec \#(stay)
        """# + "\n"
    }

    // MARK: - LaunchDaemons

    private static func plist(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \(body)
        </dict>
        </plist>

        """
    }

    /// Daily, and also at startup: launchd catches up on a run missed while
    /// the Mac slept, but not on one missed while it was off.
    static func renewPlist(_ paths: Paths = .system) -> String {
        plist("""
            <key>Label</key><string>\(renewLabel)</string>
            <key>ProgramArguments</key>
            <array><string>/bin/bash</string><string>\(paths.dir)/power-renew.sh</string><string>auto</string></array>
            <key>RunAtLoad</key><true/>
            <key>StartCalendarInterval</key>
            <dict><key>Hour</key><integer>4</integer><key>Minute</key><integer>0</integer></dict>
        """)
    }

    /// Fires at the same weekday and time as each Ligar/Acordar rule. launchd
    /// runs a job missed during sleep as soon as the Mac wakes.
    static func wakePlist(for rules: [PowerScheduleRule], _ paths: Paths = .system) -> String? {
        let wakeRules = active(rules).filter { $0.kind == .wakeOrPowerOn }
        guard !wakeRules.isEmpty else { return nil }
        var intervals = ""
        for rule in wakeRules {
            for day in Weekday.allCases where rule.days.contains(day) {
                intervals += "<dict><key>Weekday</key><integer>\(day.launchdNumber)</integer><key>Hour</key><integer>\(rule.minutes / 60)</integer><key>Minute</key><integer>\(rule.minutes % 60)</integer></dict>\n"
            }
        }
        return plist("""
            <key>Label</key><string>\(wakeLabel)</string>
            <key>ProgramArguments</key>
            <array><string>/bin/bash</string><string>\(paths.dir)/power-wake.sh</string></array>
            <key>StartCalendarInterval</key>
            <array>
        \(intervals)    </array>
        """)
    }

    // MARK: - The one command that runs with the admin password

    /// The files travel inside the command, in base64, instead of through a
    /// temp folder: whatever sat there while the password dialog is open
    /// could be swapped by any program of this user and then run as root.
    ///
    /// No `"` or `\` anywhere: this goes inside an AppleScript string.
    static func installCommand(rules: [PowerScheduleRule], skips: PowerSkipOptions, today: CalendarDay,
                               cancelRepeating: Bool) -> String {
        let paths = Paths.system
        let dir = paths.dir
        let renewPath = "\(paths.daemons)/\(renewLabel).plist"
        let wakePath = "\(paths.daemons)/\(wakeLabel).plist"
        let active = active(rules)

        func write(_ text: String, to path: String, mode: String) -> [String] {
            let new = path + ".new"
            return [
                "echo \(Data(text.utf8).base64EncodedString()) | /usr/bin/base64 -D > \(new)",
                "/usr/sbin/chown root:wheel \(new)",
                "/bin/chmod \(mode) \(new)",
                "/bin/mv -f \(new) \(path)",
            ]
        }
        func unload(_ label: String) -> String {
            "\(paths.launchctl) bootout system/\(label) >/dev/null 2>&1 || true"
        }
        /// Right after a bootout the old job may still be going away, and
        /// loading it again fails until it's gone.
        func load(_ label: String, _ path: String) -> [String] {
            // Goes between single quotes, so no language can use one here.
            let refused = L("O macOS não aceitou o serviço do agendamento. Tente salvar de novo.").replacingOccurrences(of: "'", with: "’")
            return ["for n in 1 2 3 4 5 6 7 8; do \(paths.launchctl) bootstrap system \(path) >/dev/null 2>&1 && break; /bin/sleep 1; done",
             "\(paths.launchctl) print system/\(label) >/dev/null 2>&1 || { echo '\(refused)' >&2; exit 3; }"]
        }

        var commands = ["set -e", "umask 022", "/usr/bin/install -d -m 755 -o root -g wheel \(dir)"]
        commands += write(renewScript(paths), to: "\(dir)/power-renew.sh", mode: "755")
        commands += write(wakeScript(paths), to: "\(dir)/power-wake.sh", mode: "755")
        commands += write(rulesFile(active), to: "\(dir)/power-rules.txt", mode: "644")
        commands += write(skipsFile(skips, today: today), to: "\(dir)/power-skips.txt", mode: "644")
        // The old single repeating pair would fire on top of the rules.
        if cancelRepeating { commands.append("\(paths.pmset) repeat cancel || true") }
        commands.append("/bin/bash \(dir)/power-renew.sh")

        commands.append(unload(wakeLabel))
        if let wake = wakePlist(for: active, paths) {
            commands += write(wake, to: wakePath, mode: "644")
            commands += load(wakeLabel, wakePath)
        } else {
            commands.append("/bin/rm -f \(wakePath)")
        }

        commands.append(unload(renewLabel))
        if active.isEmpty {
            commands.append("/bin/rm -f \(renewPath)")
            commands.append("/bin/rm -rf \(dir)")
        } else {
            commands += write(renewPlist(paths), to: renewPath, mode: "644")
            commands += load(renewLabel, renewPath)
        }
        return commands.joined(separator: "; ")
    }
}
