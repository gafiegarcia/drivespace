// fp-evict — drop the local copy of cloud-storage files, keeping the cloud copy.
//
// This is the command-line equivalent of Finder's "Remove Download" on a file
// inside ~/Library/CloudStorage. It calls FileManager.evictUbiquitousItem,
// which is a LOCAL-ONLY operation: it frees the bytes on disk and leaves the
// file as a placeholder that re-downloads on next open.
//
// It never calls removeItem/unlink, so it cannot delete anything from the
// cloud. (Note that `rm` on a file in ~/Library/CloudStorage *would* delete it
// from the cloud — that is a different operation entirely.)
//
// Each eviction is a synchronous round-trip to fileproviderd and takes ~120ms,
// nearly all of it spent waiting rather than computing, so the work is run on
// several threads at once. That is the difference between minutes and seconds
// on a large account.
//
// Usage: fp-evict [-j N] <path> [<path>...]
// Exit:  0 if every path was evicted, 1 if any failed, 2 on bad usage.

import Foundation

let defaultConcurrency = 16

/// Bytes actually occupied on disk. A placeholder reports its full logical
/// size via st_size but allocates no blocks, so st_blocks is the honest number.
func bytesOnDisk(_ path: String) -> Int64 {
    var st = stat()
    guard stat(path, &st) == 0 else { return 0 }
    return Int64(st.st_blocks) * 512
}

func warn(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

var paths: [String] = []
var concurrency = defaultConcurrency
var args = Array(CommandLine.arguments.dropFirst())
while let arg = args.first {
    args.removeFirst()
    if arg == "-j" {
        guard let v = args.first, let n = Int(v), n > 0 else {
            warn("-j needs a positive number")
            exit(2)
        }
        concurrency = n
        args.removeFirst()
    } else {
        paths.append(arg)
    }
}
guard !paths.isEmpty else {
    warn("usage: fp-evict [-j N] <path> [<path>...]")
    exit(2)
}

let queue = DispatchQueue(label: "evict", attributes: .concurrent)
let group = DispatchGroup()
let slots = DispatchSemaphore(value: min(concurrency, paths.count))
let tally = DispatchQueue(label: "tally")

var freed: Int64 = 0
var evicted = 0, failed = 0

for path in paths {
    slots.wait()
    queue.async(group: group) {
        defer { slots.signal() }
        // A FileManager per task: the shared instance is documented as thread
        // safe only for a subset of operations, and these are cheap to make.
        let fm = FileManager()
        let before = bytesOnDisk(path)
        do {
            try fm.evictUbiquitousItem(at: URL(fileURLWithPath: path))
            let delta = max(0, before - bytesOnDisk(path))
            tally.sync { freed += delta; evicted += 1 }
        } catch {
            tally.sync { failed += 1 }
            warn("FAIL \(path): \(error.localizedDescription)")
        }
    }
}
group.wait()

func human(_ b: Int64) -> String {
    let d = Double(b)
    if d >= 1_073_741_824 { return String(format: "%.2fG", d / 1_073_741_824) }
    if d >= 1_048_576     { return String(format: "%.1fM", d / 1_048_576) }
    if d >= 1024          { return String(format: "%.1fK", d / 1024) }
    return "\(b)B"
}
print("evicted \(evicted), failed \(failed), freed \(human(freed))")
exit(failed == 0 ? 0 : 1)
