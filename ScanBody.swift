import Foundation

// Horizontal sections: height, lateral offset, anterior offset, width and depth radii.
// Interpolate surface rings, then keep only the closest sample at each lamp.
enum ScanBody {
  struct Vertex {
    let x, z, nx, nz: Double
    let y: Int
    let contour: Bool
    let rib: Double
    let region: UInt8
  }
  static let mesh: [Vertex] = {
    var result = [Vertex]()
    func loft(_ s: [[Double]], paired: Bool = false, chest: Bool = false, feet: Bool = false) {
      for side in paired ? [-1.0, 1.0] : [1.0] {
        for i in 1..<s.count {
          let a = s[i - 1]
          let b = s[i]
          for y in Int(a[0])..<Int(b[0]) {
            func v(_ j: Int) -> Double { a[j] + (b[j] - a[j]) * (Double(y) - a[0]) / (b[0] - a[0]) }
            let r = v(3)
            let d = v(4)
            let h = Double(y - 49)
            let expansion = chest ? max(0, 1 - h * h / 361) : 0
            let count = Int(ceil(max(r, d) * 9))
            for k in 0..<count {
              let t = Double(k) * 2 * Double.pi / Double(count)
              let u = cos(t)
              let w = sin(t)
              let length = hypot(u * d, w * r)
              let vx = side * v(1) + r * u
              let vz = v(2) + d * w
              var region: UInt8 = 0
              if chest && vz > 7 {
                let rib = abs(vx) - 9 - h * 0.16
                // Local chest coordinates, before perspective and breathing.
                let centre = hypot(vx, h - 1)
                if centre < 2 {
                  region = 2
                } else if centre < 3.3 {
                  region = 3
                } else if centre < 5 {
                  region = 4
                } else if h * h / 100 + rib * rib / 35 < 1 && h < 6 + abs(vx) * 0.18 {
                  region = 1
                }
              } else if feet && y >= 193 {
                region = 5
              }
              result.append(
                Vertex(
                  x: vx, z: vz, nx: u * d / length, nz: w * r / length,
                  y: y, contour: k % max(1, count / 10) == 0, rib: expansion, region: region))
            }
          }
        }
      }
    }
    loft([
      [1, 0, 0, 2, 4], [3, 0, 0, 7, 8], [7, 0, 0, 9, 11], [13, 0, 1, 9, 11], [18, 0, 2, 8, 10],
      [23, 0, 5, 5, 7], [25, 0, 6, 3, 5],
    ])
    loft([[12, 0, 11, 1, 1], [17, 0, 12, 2, 3], [19, 0, 11, 1, 1]])
    loft(
      [
        [17, 0, 0, 6, 6], [28, 0, 0, 7, 7], [32, 0, 0, 16, 9], [36, 0, 0, 23, 11],
        [44, 0, 0, 23, 14], [51, 0, 0, 21, 14], [62, 0, 0, 17, 11], [70, 0, 0, 16, 10],
        [81, 0, -1, 19, 13], [90, 0, -2, 20, 14], [98, 0, -1, 16, 11], [103, 0, 0, 5, 5],
      ], chest: true)
    loft(
      [
        [34, 21, 0, 4, 5], [38, 24, 0, 8, 8], [44, 26, 0, 8, 9], [50, 30, 0, 6, 7],
        [58, 34, 0, 6, 7], [67, 38, -1, 5, 5], [74, 42, 0, 5.5, 6], [83, 47, 2, 4, 4],
        [91, 51, 4, 3, 3], [98, 54, 5, 4, 3], [107, 59, 6, 2, 2], [109, 60, 6, 1, 1],
      ], paired: true)
    loft([[92, 49, 5, 1, 1], [98, 49, 7, 1.5, 2], [101, 50, 8, 1, 1]], paired: true)
    loft(
      [
        [86, 10, -1, 10, 11], [97, 11, 0, 11, 14], [108, 12, 1, 10, 13], [120, 14, 2, 8, 10],
        [137, 16, 3, 6, 7], [143, 16, 3, 6, 7], [148, 17, 1, 5, 6], [158, 18, -1, 7, 9],
        [166, 19, -2, 6, 8], [180, 20, -2, 4, 5], [189, 21, -1, 3.5, 4], [194, 21, 1, 4, 6],
        [199, 22, 5, 5, 11], [202, 23, 6, 5, 12], [204, 23, 6, 4, 11],
      ], paired: true, feet: true)
    return result
  }()
  static func render(_ angle: Double, expansion: Double = 0) -> [UInt8] {
    let c = cos(angle)
    let s = sin(angle)
    var image = [UInt8](repeating: 0, count: 136 * 208)
    var depth = [Double](repeating: -100, count: image.count)
    for p in mesh {
      let movement = p.rib * expansion
      let lateral = p.x * (1 + movement * 0.058)
      let anterior = p.z + movement * (0.6 + p.z * 0.102)
      let x = 68 + Int((lateral * c + anterior * s).rounded())
      let z = anterior * c - lateral * s
      let i = p.y * 136 + x
      if z <= depth[i] { continue }
      depth[i] = z
      let edge = p.nz * c - p.nx * s
      let light = p.nx * c + p.nz * s
      let level =
        edge < 0.38
        ? 5
        : ((p.y + Int((z * 0.34).rounded())) % 5 == 0
          ? 4 : (p.contour ? 3 : (light < -0.25 ? 3 : 1)))
      let tag = p.region == 1 && (x + p.y) % 2 != 0 ? UInt8(0) : p.region
      image[i] = UInt8(level) | (tag << 3)
    }
    for i in 136..<(image.count - 136) where image[i] > 0 {
      if depth[i - 1] < depth[i] - 4 || depth[i + 1] < depth[i] - 4 || depth[i - 136] < -90
        || depth[i + 136] < -90
      {
        image[i] = (image[i] & 248) | 6
      }
    }
    return image
  }
}
