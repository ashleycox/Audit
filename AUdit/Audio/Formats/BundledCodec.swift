import Foundation

/// Resolves only the library embedded and signed with the application. Each
/// encoder instance keeps its library open for the lifetime of all function calls.
final class BundledCodec {
    private let handle: UnsafeMutableRawPointer

    init(_ name: String) throws {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent(name),
              let library = dlopen(url.path, RTLD_LOCAL | RTLD_NOW) else { throw AudioEditError.unsupportedEncoding(name) }
        handle = library
    }

    func function<T>(_ symbol: String, _ type: T.Type) throws -> T {
        guard let function = dlsym(handle, symbol) else { throw AudioEditError.unsupportedEncoding(symbol) }
        // Each caller supplies the exact C symbol signature, including its calling convention.
        // Symbol lookup can check presence but cannot validate the Swift function type.
        return unsafeBitCast(function, to: type)
    }

    deinit { dlclose(handle) }
}
