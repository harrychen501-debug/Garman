import Foundation
import CoreGraphics
import simd

/// Orthographic projection and depth test at native dot-matrix resolution.
/// Each visibility sample addresses a fixed two-point cell on the panel.
enum BodyRaster {
    static let width=90, height=126
    static let scale:Float = 124
    private static let cache: NSCache<NSString,CGImage> = {
        let c = NSCache<NSString,CGImage>()
        c.countLimit = 180
        c.totalCostLimit = 128 * 1024 * 1024
        return c
    }()
    private static let matrix:[Float] = [0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5]

    // Build the emitter footprint once per rendering, directly on the backing
    // pixel lattice. No light is ever contributed by an adjacent cell.
    private static func emitter(pitch: Int, diameter: Double, glow: Double) -> [UInt8] {
        let half = Double(pitch) * 0.5
        let softness = 0.56 / half
        var kernel = [UInt8]()
        for y in 0..<pitch {
            for x in 0..<pitch {
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let radius = sqrt(dx*dx + dy*dy)
                // At 1× a 2×2 grid has no center pixel. Use one fixed emitter
                // and leave its remaining pixels as a dim, asymmetric gutter.
                if pitch == 2 {
                    let core = min(1, diameter * 1.42)
                    let tail = (diameter - 0.45) * 0.35 + glow * 0.25
                    let amount = x+y == 0 ? core : (x+y == 1 ? tail : tail * 0.12)
                    kernel.append(UInt8((255 * amount).rounded()))
                    continue
                }
                let t = max(0, min(1, (diameter - radius) / softness))
                let core = t*t*(3 - 2*t)
                let rim = max(0, min(1, (1.0-radius) / max(0.15, 1-diameter)))
                let amount = radius >= 1 ? 0 : core + (1-core) * glow * 0.88 * rim
                kernel.append(UInt8((255 * amount).rounded()))
            }
        }
        return kernel
    }

    @_optimize(speed)
    static func image(angle:Int, diameter:Double, glow:Double, backing:Double) -> CGImage? {
        let rotation = (angle % 360 + 360) % 360
        let size = max(0.45, min(0.95, diameter))
        let power = max(0, min(1, glow))
        let pitch = Int((max(1, min(4, backing))*2).rounded())
        let key = "\(rotation)/\(size.bitPattern)/\(power.bitPattern)/\(pitch)" as NSString
        if let existing=cache.object(forKey:key) { return existing }
        let radians=Float(rotation)*Float.pi/180
        let cs=cos(radians), sn=sin(radians)
        let w=width,h=height
        func project(_ v:SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(Float(w)/2+(v.x*cs+v.z*sn)*scale,Float(h)/2+(0.5-v.y)*scale,(v.z*cs-v.x*sn)*scale)
        }
        var z=[Float](repeating:-1000,count:w*h)
        for (one,two,three) in BodyMesh.triangles {
            let a=project(one),b=project(two),c=project(three)
            let x0=max(0,Int(min(a.x,b.x,c.x))), x1=min(w-1,Int(max(a.x,b.x,c.x)))
            let y0=max(0,Int(min(a.y,b.y,c.y))), y1=min(h-1,Int(max(a.y,b.y,c.y)))
            let u=b-a, v=c-a, d=u.x*v.y-u.y*v.x
            guard abs(d)>0.0001,x1>=x0,y1>=y0 else {continue}
            for y in y0...y1 {
                let dy=Float(y)+0.5-a.y
                for x in x0...x1 {
                    let dx=Float(x)+0.5-a.x
                    let p=(dx*v.y-dy*v.x)/d
                    let q=(dy*u.x-dx*u.y)/d
                    if p >= -0.0001 && q >= -0.0001 && p+q <= 1.0001 {
                        let pos=y*w+x
                        z[pos]=max(z[pos],a.z+p*u.z+q*v.z)
                    }
                }
            }
        }
        let pixelsWide = w * pitch, pixelsHigh = h * pitch
        var rgba=[UInt8](repeating:0,count:pixelsWide*pixelsHigh*4)
        let palette:[[UInt8]]=[[135,38,107],[246,70,161],[255,159,129],[240,241,76],[249,255,127],[255,255,195]]
        let ends:[[UInt8]]=[[64,103,48],[103,193,65],[158,243,61],[196,255,85],[215,255,105],[245,255,181]]
        let kernel = emitter(pitch: pitch, diameter: size, glow: power)
        // Only twelve possible light colors; precompute premultiplied RGBA
        // for every physical pixel so no falloff math runs in the depth loop.
        let tiles = (palette + ends).map { rgb in
            kernel.map { alpha -> SIMD4<UInt8> in
                func premultiply(_ c: UInt8) -> UInt8 { UInt8((Int(c)*Int(alpha)+127)/255) }
                return SIMD4(premultiply(rgb[0]),premultiply(rgb[1]),premultiply(rgb[2]),alpha)
            }
        }
        for y in 1..<(h-1) {
            for x in 1..<(w-1) {
                let i=y*w+x, depth=z[i]
                if depth < -500 {continue}
                let edge=min(z[i-1],z[i+1],z[i-w],z[i+w]) < depth-3.0
                let dx=(z[i-1]-z[i+1])*0.5
                let dy=(z[i-w]-z[i+w])*0.5
                let n=simd_normalize(SIMD3<Float>(dx,dy,1))
                let light=simd_dot(n,SIMD3<Float>(-0.36,-0.52,0.78))
                let dither=matrix[(x%4)+(y%4)*4]/16
                let v:Float = (0.48*light+0.52*n.z)*4.1 + dither*1.45
                let level=edge ? (dither>0.45 ? 1:0) : max(0,min(5,Int(v)))
                let outer = abs(Float(x)+0.5-Float(w)/2)>Float(w)*0.32 && y>49
                let tile = tiles[level + ((outer || y>119 || (y>3 && y<15)) ? 6 : 0)]
                for row in 0..<pitch {
                    var j=((y*pitch+row)*pixelsWide+x*pitch)*4
                    for column in 0..<pitch {
                        let pixel = tile[row*pitch+column]
                        rgba[j]=pixel.x; rgba[j+1]=pixel.y; rgba[j+2]=pixel.z; rgba[j+3]=pixel.w
                        j += 4
                    }
                }
            }
        }
        guard let data=CGDataProvider(data:Data(rgba) as CFData),let img=CGImage(width:pixelsWide,height:pixelsHigh,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:pixelsWide*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),provider:data,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else { return nil }
        cache.setObject(img,forKey:key,cost:rgba.count)
        return img
    }
}
