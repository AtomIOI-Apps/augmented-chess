import ChessCore

extension EffectRegistry {
    /// The board's plain ring stays for everything no card effect draws yet.
    public static func keepsHalo(_ view: SquareView) -> Bool {
        keepsHalo(heir: view.status?.isHeir == true, badges: (view.badges).map(\.source))
    }
}
