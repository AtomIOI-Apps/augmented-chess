/// Where the pieces a player has taken stand on the table: in a row along that player's edge of the
/// board, in the order they were taken. In the 3D board's space.
public enum CapturedRow {
    /// Small enough for the strip of stone between the board's frame and the table's edge.
    public static let scale = 0.55
    /// Middle of the strip: the frame ends at 0.54, the table at 0.59.
    public static let distance = 0.566
    /// Height of the table's stone.
    public static let height = (GardenScene.tableTop - GardenScene.boardSurface) / GardenSeat.boardScale
    /// Every piece but the King.
    public static let room = 15

    /// From the seat the front edge of the table is in view up to 0.53; a Queen needs 0.03 beside her middle.
    private static let end = 0.475
    /// Half the width of a Sixfold flower, which lies in the middle of the strip, with a piece's foot.
    private static let flower = 0.115

    /// Sideways places, from the player's left to right.
    public static func places(_ count: Int, leavesMiddle: Bool) -> [Double] {
        let count = min(max(0, count), room)
        guard leavesMiddle else {
            // From the left end, so that a new piece never moves the others.
            let gap: Double = 2 * end / Double(room - 1)
            return (0..<count).map { (index: Int) -> Double in Double(index) * gap - end }
        }
        let left = 8
        let gap: Double = (end - flower) / Double(left - 1)
        return (0..<count).map { (index: Int) -> Double in
            if index < left { return Double(index) * gap - end }
            return Double(index - left) * gap + flower
        }
    }
}
