import Foundation

extension Fx {
    public static func sine(_ x: Float) -> Float { sin(x) }
    public static func cosine(_ x: Float) -> Float { cos(x) }
    public static func angle(_ y: Float, _ x: Float) -> Float { atan2(y, x) }
    public static func power(_ x: Float, _ k: Float) -> Float { pow(x, k) }
}
