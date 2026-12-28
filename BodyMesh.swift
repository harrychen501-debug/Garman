import Foundation

/// A standing figure in a seamless training suit. Coordinates are fractions of height.
/// Section measurements run upward; positive z is anterior. Only built once.
enum BodyMesh {
    typealias Point = SIMD3<Float>
    typealias Face = (Point, Point, Point)
    static let triangles: [Face] = make()

    private struct Ring {
        let y, x, z, w, front, back: Float
        init(_ y: Float, _ x: Float, _ z: Float, _ w: Float, _ front: Float, _ back: Float) {
            self.y = y; self.x = x; self.z = z
            self.w = w; self.front = front; self.back = back
        }
    }

    /// Bell-shaped displacement in local surface coordinates.
    private static func bump(_ u: Float, _ v: Float) -> Float { expf(-u*u - v*v) }

    private static func make() -> [Face] {
        var mesh = [Face]()
        mesh.reserveCapacity(7800)
        // Coordinates in thousandths simplify authoring of adjacent sections.
        func loft(_ rings: [Ring], _ sides: Int, mirror: Bool = false,
                  sculpt: (Point, Float, Float) -> Point = { p, _, _ in p }) {
            var lower = [Point]()
            for r in rings {
                var upper = [Point]()
                upper.reserveCapacity(sides)
                for i in 0..<sides {
                    let a = 2 * Float.pi * Float(i) / Float(sides)
                    let u = sinf(a), v = cosf(a)
                    let pos = Point(r.x + r.w * u, r.y, r.z + (v > 0 ? r.front : r.back) * v)
                    // Pole vertices must coincide even for relief depending on angle.
                    var p = (r.w == 0 ? sculpt(pos, 0, 0) : sculpt(pos, u, v)) * 0.001
                    if mirror { p.x = -p.x }
                    upper.append(p)
                }
                if !lower.isEmpty {
                    for i in 0..<sides {
                        let j = (i + 1) % sides
                        let a = lower[i], b = lower[j], c = upper[i], d = upper[j]
                        if a != b { mesh.append(mirror ? (a,c,b) : (a,b,c)) }
                        if c != d { mesh.append(mirror ? (b,c,d) : (b,d,c)) }
                    }
                }
                lower = upper
            }
        }

        // The jaw advances from the neck, the occiput rolls back, and the brow
        // and bridge are modeled on the face itself rather than as separate parts.
        loft([
            Ring(871,0,35,0,0,0), Ring(874,0,27,14,19,13),
            Ring(880,0,14,23,35,26), Ring(888,0,5,31,44,39),
            Ring(895,0,1,34,49,46), Ring(901,0,0,35,48,50),
            Ring(909,0,0,37,47,53), Ring(915,0,0,39,46,55),
            Ring(924,0,-1,40,47,56), Ring(933,0,-1,40,48,57),
            Ring(941,0,-2,40,51,57), Ring(951,0,-3,41,50,56),
            Ring(963,0,-4,40,48,53), Ring(974,0,-5,37,44,48),
            Ring(984,0,-6,32,37,40), Ring(992,0,-6,24,27,29),
            Ring(998,0,-6,13,14,15), Ring(1000,0,-6,0,0,0)
        ], 24) { p, _, v in
            guard v > 0 else { return p }
            var q = p
            let x = abs(p.x), y = p.y
            q.z += 9 * bump(x/7, (y-915)/7) + 5 * bump(x/6, (y-925)/14)
            q.z -= 4 * bump((x-15)/9, (y-932)/5)
            q.z += 2 * bump((x-17)/12, (y-939)/4)
            q.z += 3 * bump((x-21)/11, (y-920)/8)
            q.z += 1.7 * bump(x/14, (y-899)/5)
            return q
        }

        // One continuous trunk including collar and neck. The horizontal profile
        // becomes broader across the ribs and narrows below the costal margin.
        loft([
            Ring(452,0,-1,0,0,0), Ring(459,0,-1,46,37,40),
            Ring(473,0,-2,72,52,60), Ring(491,0,-3,86,60,69),
            Ring(511,0,-2,90,65,68), Ring(531,0,0,88,66,61),
            Ring(550,0,1,82,64,54), Ring(573,0,2,77,61,49),
            Ring(597,0,2,75,60,47), Ring(621,0,1,78,60,49),
            Ring(647,0,0,84,61,54), Ring(672,0,-1,91,65,60),
            Ring(696,0,-2,100,68,65), Ring(717,0,-3,106,71,68),
            Ring(733,0,-4,108,75,70), Ring(750,0,-5,108,76,70),
            Ring(768,0,-6,109,72,67), Ring(785,0,-7,119,64,62),
            Ring(799,0,-8,126,56,57), Ring(812,0,-9,120,46,49),
            Ring(822,0,-10,99,39,42), Ring(830,0,-11,72,34,38),
            Ring(841,0,-11,48,31,34), Ring(850,0,-9,36,31,33),
            Ring(862,0,-6,32,32,33), Ring(880,0,-5,32,34,35),
            Ring(900,0,-4,34,37,38), Ring(911,0,-5,0,0,0)
        ], 32) { p, u, v in
            var q = p
            let x = abs(p.x), y = p.y
            if v > 0 {
                // Paired chest contours, collarbones and a soft abdominal wall.
                q.z += 9 * bump((x-49)/39, (y-746)/28)
                q.z -= 3 * bump(x/9, (y-748)/52)
                q.z += 3 * bump((x-48)/40, (y-791-x*0.13)/5)
                for h: Float in [619, 652, 683] {
                    q.z += 3.0 * bump((x-23)/21, (y-h)/15)
                }
                q.z += 3 * bump((x-61)/16, (y-633)/57)
                q.z += 2 * bump((x-19)/7, (y-851)/31)
            } else {
                q.z += 4 * bump(x/10, (y-710)/104)
                q.z -= 6 * bump((x-53)/26, (y-757)/51)
                q.z -= 4 * bump((x-26)/16, (y-669)/97)
            }
            q.x += u * 3 * bump((x-86)/21, (y-694)/45)
            return q
        }

        for flip in [false,true] {
            loft([
                Ring(899,38,-5,0,0,0), Ring(906,40,-6,4,6,6),
                Ring(918,41,-7,5,8,8), Ring(930,41,-7,5,8,9),
                Ring(936,40,-6,3,5,6), Ring(938,39,-6,0,0,0)
            ], 8, mirror: flip)
            // Shoulders, relaxed upper arms and forearms. Small forward bend at
            // the elbow keeps the hands in front of the lateral body plane.
            loft([
                Ring(463,257,27,0,0,0), Ring(478,251,23,14,14,14),
                Ring(490,245,20,15,17,17), Ring(505,238,15,16,18,18),
                Ring(527,228,9,18,21,22), Ring(549,218,3,21,25,25),
                Ring(570,207,-2,25,29,28), Ring(588,198,-6,27,31,29),
                Ring(603,192,-8,26,28,28), Ring(616,185,-11,24,24,26),
                Ring(629,179,-12,24,23,26), Ring(640,174,-13,25,25,25),
                Ring(656,167,-13,26,31,30), Ring(673,159,-11,30,35,34),
                Ring(696,150,-8,33,38,37), Ring(717,141,-7,34,39,40),
                Ring(737,133,-6,35,39,43), Ring(755,126,-5,39,43,46),
                Ring(773,119,-6,42,48,49), Ring(791,111,-7,43,49,49),
                Ring(806,105,-8,39,44,43), Ring(818,100,-10,30,31,35),
                Ring(824,96,-11,18,21,22), Ring(826,94,-11,0,0,0)
            ], 16, mirror: flip) { p, u, v in
                var q = p
                q.z += v * (3 * bump(u/0.62, (p.y-691)/32) + 2 * bump(u/0.7, (p.y-576)/29))
                q.x += 2 * bump((u-0.8)/0.35, (p.y-761)/31)
                return q
            }
            // Relaxed palms, fingers and an abducted thumb. Palms rotate partly
            // inward, so the ulnar side falls behind the thumb in profile.
            loft([
                Ring(429,272,38,0,0,0), Ring(434,270,37,18,13,13),
                Ring(445,266,34,21,15,15), Ring(459,260,30,21,16,16),
                Ring(473,254,26,17,15,15), Ring(485,248,22,14,15,15),
                Ring(495,243,19,0,0,0)
            ], 12, mirror: flip) { p, u, _ in
                Point(p.x, p.y, p.z - 8*u)
            }
            for n in 0..<4 {
                let dx = Float(n)*9 - 13.5
                let x = 268 + dx, z = 36 - dx*0.52
                let len: Float = [46, 50, 46, 39][n]
                let radius: Float = [5.4,5.5,5.1,4.6][n]
                let fingers = [Float(0),0.16,0.45,0.74,0.94,1].map { f -> Ring in
                    let size: Float = f == 0 || f == 1 ? 0 : (f < 0.7 ? radius : radius*0.8)
                    return Ring(448-len*f, x+15*f+dx*f*0.15-4*f*f, z+len*0.15*f+5*f*f, size, size, size)
                }
                loft(fingers, 7, mirror: flip)
            }
            loft([
                Ring(421,247,61,0,0,0), Ring(425,246,60,5,5,5),
                Ring(438,245,54,7,7,7), Ring(453,247,45,9,10,10),
                Ring(465,251,37,9,10,10), Ring(477,253,29,0,0,0)
            ], 8, mirror: flip)

            // Straight weight-bearing leg. Ankle bones, patella and the rolling
            // transition from quadriceps through the knee into the calf.
            loft([
                Ring(17,92,-8,0,0,0), Ring(32,92,-8,19,27,25),
                Ring(45,92,-8,21,26,26), Ring(57,91,-8,21,25,24),
                Ring(72,90,-7,18,24,22), Ring(95,89,-6,19,26,24),
                Ring(122,87,-5,22,28,30), Ring(149,85,-4,26,31,38),
                Ring(175,83,-3,31,33,45), Ring(197,81,-1,34,35,47),
                Ring(215,80,1,34,36,42), Ring(234,78,3,31,35,35),
                Ring(251,76,5,30,35,32), Ring(265,74,6,32,37,33),
                Ring(279,72,6,34,37,35), Ring(295,70,4,35,40,38),
                Ring(317,68,2,38,45,44), Ring(345,65,1,42,51,50),
                Ring(372,62,0,46,56,55), Ring(399,59,-1,49,60,59),
                Ring(424,56,-2,51,62,62), Ring(447,53,-3,52,61,63),
                Ring(466,51,-3,51,57,61), Ring(484,49,-3,47,52,55),
                Ring(503,47,-3,38,40,42), Ring(519,46,-3,0,0,0)
            ], 20, mirror: flip) { p, u, v in
                var q = p
                if v > 0 {
                    q.z += 4 * bump(u/0.48, (p.y-267)/13)
                    q.z += 3 * bump((u+0.16)/0.26, (p.y-165)/73)
                    q.z += 5 * bump((u-0.22)/0.56, (p.y-381)/62)
                    q.z += 4 * bump((u+0.56)/0.3, (p.y-310)/24)
                } else {
                    q.z -= 4 * bump((u+0.37)/0.4, (p.y-197)/29)
                    q.z -= 3 * bump((u-0.41)/0.35, (p.y-189)/28)
                }
                return q
            }

            // Barely turned-out fitted shoes. The sole is flat and the dorsum
            // slopes back toward the ankle; z is offset forward from the heel.
            loft([
                Ring(0,92,37,0,0,0), Ring(0,92,37,23,69,72),
                Ring(5,92,37,26,75,76), Ring(12,92,37,27,76,76),
                Ring(19,92,36,27,73,74), Ring(26,92,28,26,67,65),
                Ring(34,92,14,24,49,49), Ring(44,92,3,22,36,37),
                Ring(55,92,-5,20,27,28), Ring(66,91,-7,0,0,0)
            ], 16, mirror: flip) { p, _, _ in
                let taper = 1 + 0.13 * tanhf((p.z-37)/25)
                return Point(92+(p.x-92)*taper + (p.z+8)*0.105, p.y, p.z)
            }
        }
        return mesh
    }
}
