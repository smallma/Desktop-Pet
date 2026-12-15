import Foundation
import Darwin

final class SingleInstance {
    private var descriptor: Int32 = -1
    func acquire(at url: URL) throws -> Bool {
        descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return true }
        let failure = errno
        close(descriptor); descriptor = -1
        if failure == EWOULDBLOCK { return false }
        throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
    }
    deinit { if descriptor >= 0 { close(descriptor) } }
}
