
import Foundation
@main struct M { static func main() {
 let size = CGSize(width: 393, height: 852)
 for t in [0.95, 1.1, GardenFlight.duration] {
  let c = GardenFlight.camera(at: t, idle: 0, size: size)
  let a = GardenScene.pedestalArea(camera: c, size: size) ?? CGRect(x: 0, y: 0, width: 0, height: -1)
  let f = c.focal * 852 / GardenScene.referenceHeight
  let v: [Double] = [c.x, c.y, c.z, f, 393, 852, c.centre * 852, 0.5, cos(c.roll), sin(c.roll), GardenScene.overscan, 0, sin(c.pitch), cos(c.pitch),
   GardenScene.tableHalfWidth, GardenScene.tableTop, GardenScene.tableFront, GardenScene.tableBack, a.origin.x, a.origin.y, a.origin.x + a.size.width, a.origin.y + a.size.height, GardenScene.tableZ]
  print(t, v.map { String($0) }.joined(separator: " "))
 } } }
