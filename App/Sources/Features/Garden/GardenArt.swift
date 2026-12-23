import AppCore
import SwiftUI
import UIKit
import os

/// The garden's images, decoded ahead of the flight. The first flight brings in the table, the board
/// pieces and a second shader all at once; without this they are unpacked while the camera moves.
enum GardenArt {
    private static let decoded = OSAllocatedUnfairLock<[String: Image]>(uncheckedState: [:])

    private static let names: Set<String> =
        Set(GardenScene.props.map(\.sprite))
            .union(GardenScene.tablePieces.map(\.sprite))
            .union(["garden-door", "garden-apron", "garden-legL", "garden-legR", "garden-floor", "garden-table"])

    /// The decoded image, or the one from the asset catalog while the warm-up has not reached it.
    static func image(_ name: String) -> Image {
        decoded.withLockUnchecked { $0[name] } ?? Image(name)
    }

    /// Decodes every image and compiles both shaders off the main thread. Safe to call again.
    nonisolated static func warmUp() async {
        await compileShaders()
        for name in names.sorted() {
            let done: Bool = decoded.withLockUnchecked { $0[name] != nil }
            guard !done, !Task.isCancelled, let source = UIImage(named: name),
                  let ready = await source.byPreparingForDisplay() else { continue }
            let image = Image(uiImage: ready)
            decoded.withLockUnchecked { $0[name] = image }
        }
    }

    /// Only the functions and argument types matter here, not the values.
    private nonisolated static func compileShaders() async {
        let blank: Shader.Argument = .float4(0.0, 0.0, 0.0, 0.0)
        let floor: Shader = ShaderLibrary.gardenFloor(
            .image(Image("garden-floor")), blank, blank, blank, blank, blank, .float2(1.0, 1.0))
        let table: Shader = ShaderLibrary.gardenTableTop(
            .image(Image("garden-table")), blank, blank, blank, blank)
        // A failure only means the shader compiles on first use.
        try? await floor.compile(as: .shapeStyle)
        try? await table.compile(as: .shapeStyle)
    }
}
