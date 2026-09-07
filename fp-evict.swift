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
// Usage: fp-evict <path> [<path>...]
// Exit:  0 if every path was evicted, 1 if any failed, 2 on bad usage.

import Foundation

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

let paths = Array(CommandLine.arguments.dropFirst())
guard !paths.isEmpty else {
    warn("usage: fp-evict <path> [<path>...]")
    exit(2)
}

var freed: Int64 = 0
var evicted = 0, failed = 0

for path in paths {
    let before = bytesOnDisk(path)
    do {
        try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: path))
        freed += max(0, before - bytesOnDisk(path))
        evicted += 1
    } catch {
        failed += 1
        warn("FAIL \(path): \(error.localizedDescription)")
    }
}

let gb = Double(freed) / 1_073_741_824
print("evicted \(evicted), failed \(failed), freed \(String(format: "%.2f", gb)) GB")
exit(failed == 0 ? 0 : 1)
