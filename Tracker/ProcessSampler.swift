import Darwin
import Foundation
import IOKit.pwr_mgt

struct ProcessSnapshot {
    let pid: Int32
    let name: String
    let user: String
    let cpuPercent: Double   // percent of one core; 100% = one full core
    let rssMB: Double
    let vsizeMB: Double         // virtual size, for the inspector's Memory tab
    let threads: Int
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double
    let diskReadTotal: Double   // cumulative bytes read (lifetime)
    let diskWriteTotal: Double  // cumulative bytes written (lifetime)
    let powerWatts: Double      // billed + serviced energy / interval
    let energyJoules: Double    // cumulative billed + serviced energy (lifetime)
    let cpuTimeSeconds: Double  // cumulative user+system CPU time
    let idleWakeups: Int        // package idle wake-ups during the interval
    let isTranslated: Bool      // running under Rosetta → Kind = Intel
    let execPath: String        // executable path, for the process icon
    let ppid: Int32             // parent pid (0 if unknown)

    // Network, merged in by the app from NetworkSampler (nettop) after
    // sampling — zero for processes with no sockets.
    var netRxBytesPerSec = 0.0
    var netTxBytesPerSec = 0.0
    var netRxTotal = 0.0        // cumulative bytes received
    var netTxTotal = 0.0        // cumulative bytes sent
    var netRxPackets = 0.0      // cumulative packets received
    var netTxPackets = 0.0      // cumulative packets sent

    // Merged in from SleepAssertions (Energy tab's "Preventing Sleep").
    var preventsSleep = false
}

/// PIDs currently holding power assertions that keep the machine awake —
/// public IOKit API, same source as `pmset -g assertions`.
enum SleepAssertions {
    private static let preventing: Set<String> = [
        "PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep",
        "PreventSystemSleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion",
    ]

    static func pids() -> Set<pid_t> {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess,
              let byPid = dict?.takeRetainedValue() as? [Int: [[String: Any]]] else {
            return []
        }
        var out = Set<pid_t>()
        for (pid, assertions) in byPid {
            for a in assertions {
                if let type = a[kIOPMAssertionTypeKey as String] as? String,
                   preventing.contains(type) {
                    out.insert(pid_t(pid))
                    break
                }
            }
        }
        return out
    }
}

/// Per-process facts that don't change while a process lives, read on demand
/// for the inspector rather than sampled for every row on every tick.
enum ProcessDetails {
    /// Wall-clock start time. From kinfo_proc rather than proc_bsdinfo's
    /// pbi_start_tvsec because the sysctl works across users, where
    /// PROC_PIDTBSDINFO returns EPERM for every process we don't own
    /// (launchd, WindowServer, all the root daemons).
    static func startTime(pid: pid_t) -> Date? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let tv = info.kp_proc.p_un.__p_starttime
        guard tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(tv.tv_sec)
                    + Double(tv.tv_usec) / 1_000_000)
    }

    /// Environment variables, out of the copy of the process's startup stack
    /// that KERN_PROCARGS2 returns. Fixed for the process's lifetime, so the
    /// caller can read it once.
    static func environment(pid: pid_t) -> ProcessEnvironment {
        var argmaxMIB: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        guard sysctl(&argmaxMIB, 2, &argmax, &argmaxSize, nil, 0) == 0,
              argmax > 0 else { return .notPermitted }

        let header = MemoryLayout<Int32>.size
        var buf = [CChar](repeating: 0, count: Int(argmax))
        var used = Int(argmax)
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buf, &used, nil, 0) == 0, used > header else {
            return .notPermitted
        }

        // Layout: argc, the exec path, NUL padding, argc arguments, then the
        // environment — all NUL-terminated strings back to back.
        let nargs = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = header
        func take() -> String {
            let start = i
            while i < used, buf[i] != 0 { i += 1 }
            let s = String(decoding: buf[start..<i].map { UInt8(bitPattern: $0) },
                           as: UTF8.self)
            i += 1                                  // step over the terminator
            return s
        }
        _ = take()                                  // exec path
        while i < used, buf[i] == 0 { i += 1 }      // its alignment padding
        for _ in 0..<max(0, nargs) where i < used { _ = take() }

        // An empty string ends the environment. Past it lies the apple[]
        // vector (executable_cdhash=…, th_port=…, security_config=…), which
        // is shaped like environment but isn't any of the process's business.
        var vars: [(name: String, value: String)] = []
        while i < used, buf[i] != 0 {
            let s = take()
            guard let eq = s.firstIndex(of: "=") else { continue }
            vars.append((String(s[..<eq]), String(s[s.index(after: eq)...])))
        }
        return vars.isEmpty ? .withheld : .variables(vars)
    }
}

/// How much of a process's environment the kernel was willing to give us.
enum ProcessEnvironment {
    /// Refused outright — the process belongs to another user.
    case notPermitted
    /// Readable, but the environment block was stripped. macOS withholds it
    /// for platform and other restricted binaries, so most Apple-signed
    /// processes land here even though they run as us.
    case withheld
    case variables([(name: String, value: String)])
}

final class ProcessSampler {
    private struct Prev {
        let cpuNanos: UInt64
        let diskBytesRead: UInt64
        let diskBytesWritten: UInt64
        let energyNanoJoules: UInt64
        let idleWkups: UInt64
        let sampleAt: UInt64   // mach_absolute_time
    }

    private var prev: [Int32: Prev] = [:]
    private var userCache: [uid_t: String] = [:]
    // Per-pid identity (fixed for a process's lifetime) — cached to avoid a
    // syscall every sample; pruned to live PIDs in `sample()`.
    private var pathCache: [Int32: String] = [:]
    private var translatedCache: [Int32: Bool] = [:]
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Drop the per-pid baseline. The next `sample()` will return 0% CPU /
    /// 0 B/s / 0 W for every process, with real numbers landing on the call
    /// after that. Use when the consumer has been idle and a stale baseline
    /// would yield a misleading long-window average.
    func reset() {
        prev.removeAll(keepingCapacity: true)
    }

    func sample() -> [ProcessSnapshot] {
        let now = mach_absolute_time()
        let pids = listAllPIDs()
        var live: Set<Int32> = []
        var out: [ProcessSnapshot] = []
        out.reserveCapacity(pids.count)

        for pid in pids where pid > 0 {
            live.insert(pid)
            guard let snap = snapshot(pid: pid, now: now) else { continue }
            out.append(snap)
        }

        // Drop dead PIDs from the caches so they don't grow forever.
        prev = prev.filter { live.contains($0.key) }
        pathCache = pathCache.filter { live.contains($0.key) }
        translatedCache = translatedCache.filter { live.contains($0.key) }

        out.sort { $0.cpuPercent > $1.cpuPercent }
        return out
    }

    private func snapshot(pid: Int32, now: UInt64) -> ProcessSnapshot? {
        var taskInfo = proc_taskinfo()
        let ti = withUnsafeMutablePointer(to: &taskInfo) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr,
                         Int32(MemoryLayout<proc_taskinfo>.size))
        }
        // Other users' processes can't be stat'ed without entitlements, but
        // they still exist — list them with identity only (blank stats) so
        // the All / System scopes aren't silently just "my processes".
        guard ti == Int32(MemoryLayout<proc_taskinfo>.size) else {
            return minimalSnapshot(pid: pid)
        }

        let totalNanos = machTicksToNanos(taskInfo.pti_total_user + taskInfo.pti_total_system)

        // proc_pid_rusage_v6 gives cumulative disk I/O (bytes) and modeled
        // energy (nanojoules billed + serviced). Diff between samples gives
        // bytes/sec and watts respectively. V6 requires macOS 14+.
        var ru = rusage_info_v6()
        var rRead: UInt64 = 0
        var rWritten: UInt64 = 0
        var rEnergy: UInt64 = 0
        var rIdle: UInt64 = 0
        let ruOK = withUnsafeMutablePointer(to: &ru) { ptr -> Bool in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                proc_pid_rusage(pid, RUSAGE_INFO_V6, rptr) == 0
            }
        }
        if ruOK {
            rRead = ru.ri_diskio_bytesread
            rWritten = ru.ri_diskio_byteswritten
            rEnergy = ru.ri_billed_energy &+ ru.ri_serviced_energy
            rIdle = ru.ri_pkg_idle_wkups
        }

        let cpuPercent: Double
        let diskReadPerSec: Double
        let diskWritePerSec: Double
        let powerWatts: Double
        let idleWakeups: Int
        if let p = prev[pid] {
            let deltaCPU = totalNanos &- p.cpuNanos
            let deltaWallNanos = machTicksToNanos(now &- p.sampleAt)
            cpuPercent = deltaWallNanos > 0
                ? (Double(deltaCPU) / Double(deltaWallNanos)) * 100.0 : 0
            let secs = Double(deltaWallNanos) / 1_000_000_000.0
            if secs > 0 {
                diskReadPerSec  = Double(rRead    &- p.diskBytesRead)    / secs
                diskWritePerSec = Double(rWritten &- p.diskBytesWritten) / secs
                // (delta nJ) / (delta ns) = W, so just divide raw.
                powerWatts = Double(rEnergy &- p.energyNanoJoules)
                             / Double(deltaWallNanos)
            } else {
                diskReadPerSec = 0
                diskWritePerSec = 0
                powerWatts = 0
            }
            idleWakeups = Int(rIdle &- p.idleWkups)   // count over the interval
        } else {
            cpuPercent = 0          // first sample: no baseline yet
            diskReadPerSec = 0
            diskWritePerSec = 0
            powerWatts = 0
            idleWakeups = 0
        }
        prev[pid] = Prev(cpuNanos: totalNanos,
                         diskBytesRead: rRead, diskBytesWritten: rWritten,
                         energyNanoJoules: rEnergy,
                         idleWkups: rIdle,
                         sampleAt: now)

        var bsd = proc_bsdinfo()
        let bi = withUnsafeMutablePointer(to: &bsd) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr,
                         Int32(MemoryLayout<proc_bsdinfo>.size))
        }
        let bsdOK = bi == Int32(MemoryLayout<proc_bsdinfo>.size)
        let uid: uid_t = bsdOK ? bsd.pbi_uid : 0
        let ppid: Int32 = bsdOK ? Int32(bsd.pbi_ppid) : 0

        let name = procName(pid: pid)
        let user = username(uid: uid)
        let rssMB = Double(taskInfo.pti_resident_size) / (1024 * 1024)
        let vsizeMB = Double(taskInfo.pti_virtual_size) / (1024 * 1024)
        let threads = Int(taskInfo.pti_threadnum)
        let cpuTimeSeconds = Double(totalNanos) / 1_000_000_000.0
        let energyJoules = Double(rEnergy) / 1_000_000_000.0  // nanojoules → joules

        return ProcessSnapshot(pid: pid, name: name, user: user,
                               cpuPercent: cpuPercent, rssMB: rssMB,
                               vsizeMB: vsizeMB,
                               threads: threads,
                               diskReadBytesPerSec: diskReadPerSec,
                               diskWriteBytesPerSec: diskWritePerSec,
                               diskReadTotal: Double(rRead),
                               diskWriteTotal: Double(rWritten),
                               powerWatts: powerWatts,
                               energyJoules: energyJoules,
                               cpuTimeSeconds: cpuTimeSeconds,
                               idleWakeups: idleWakeups,
                               isTranslated: translated(pid: pid),
                               execPath: path(pid: pid),
                               ppid: ppid)
    }

    /// Executable path, cached for the pid's lifetime (used for the icon).
    private func path(pid: Int32) -> String {
        if let c = pathCache[pid] { return c }
        // proc_pidpath wants a PROC_PIDPATHINFO_MAXSIZE (= 4*MAXPATHLEN) buffer;
        // that macro isn't imported into Swift, so size from MAXPATHLEN directly.
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        let p = n > 0 ? String(cString: buf) : ""
        pathCache[pid] = p
        return p
    }

    /// Whether the process runs under Rosetta (Kind = Intel). Cached; the
    /// translation status is fixed for a process's lifetime. P_TRANSLATED
    /// (0x20000) isn't surfaced as a Swift constant, so it's inlined.
    private func translated(pid: Int32) -> Bool {
        if let c = translatedCache[pid] { return c }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        let rc = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        let result = rc == 0 && (info.kp_proc.p_flag & 0x20000) != 0
        translatedCache[pid] = result
        return result
    }

    private func listAllPIDs() -> [Int32] {
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0 else { return [] }
        let capacity = Int(needed) / MemoryLayout<Int32>.size + 16
        var buf = [Int32](repeating: 0, count: capacity)
        let got = buf.withUnsafeMutableBufferPointer { ptr -> Int32 in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, ptr.baseAddress,
                          Int32(capacity * MemoryLayout<Int32>.size))
        }
        guard got > 0 else { return [] }
        let count = Int(got) / MemoryLayout<Int32>.size
        return Array(buf.prefix(count))
    }

    private func procName(pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: Int(2 * MAXPATHLEN))
        let n = buf.withUnsafeMutableBufferPointer { ptr in
            proc_name(pid, ptr.baseAddress, UInt32(ptr.count))
        }
        if n > 0 { return String(cString: buf) }
        return "pid \(pid)"
    }

    /// Identity-only row for a process whose stats we can't read (other
    /// users' processes): name + uid from sysctl, everything else zero.
    private func minimalSnapshot(pid: Int32) -> ProcessSnapshot? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let comm = withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        // p_comm is capped at 16 characters, and it carries no path so the row
        // would get a generic icon. proc_pidpath works for other users'
        // processes too and gives both in full.
        let execPath = path(pid: pid)
        let name = execPath.isEmpty ? comm : (execPath as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        return ProcessSnapshot(pid: pid, name: name,
                               user: username(uid: info.kp_eproc.e_ucred.cr_uid),
                               cpuPercent: 0, rssMB: 0, vsizeMB: 0,
                               threads: 0,
                               diskReadBytesPerSec: 0, diskWriteBytesPerSec: 0,
                               diskReadTotal: 0, diskWriteTotal: 0,
                               powerWatts: 0, energyJoules: 0,
                               cpuTimeSeconds: 0, idleWakeups: 0,
                               isTranslated: false, execPath: execPath,
                               ppid: Int32(info.kp_eproc.e_ppid))
    }

    private func username(uid: uid_t) -> String {
        if let cached = userCache[uid] { return cached }
        guard let pw = getpwuid(uid), let cName = pw.pointee.pw_name else {
            let fallback = "\(uid)"
            userCache[uid] = fallback
            return fallback
        }
        let name = String(cString: cName)
        userCache[uid] = name
        return name
    }

    private func machTicksToNanos(_ ticks: UInt64) -> UInt64 {
        // (ticks * numer) / denom, scaled to avoid overflow on huge counters.
        let numer = UInt64(timebase.numer)
        let denom = UInt64(timebase.denom)
        if numer == denom { return ticks }
        let high = ticks / denom
        let low = ticks % denom
        return high * numer + (low * numer) / denom
    }
}
