// The server program. Settings come from the environment, see the README.

import Dispatch
import Foundation
import RefereeKit

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

/// Outside the main actor: the handlers run on a dispatch queue.
nonisolated func watchSignals(_ received: AsyncStream<Int32>.Continuation) -> [any DispatchSourceSignal] {
    [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { received.yield(number) }
        source.resume()
        return source
    }
}

let (signals, received) = AsyncStream.makeStream(of: Int32.self)
let sources = watchSignals(received)

do {
    let server = try await RefereeServer.start(try Settings.fromEnvironment())
    for await _ in signals { break }
    await server.stop()
    withExtendedLifetime(sources) {}
    exit(0)
} catch let error as Settings.Invalid {
    Log.standardError("error: \(error)")
    exit(2)
} catch {
    Log.standardError("error: could not start (check the address, port and data folder)")
    exit(1)
}
