import Foundation

// Heroic Male Base Mesh (Mint, CC0), packed by Tools/prepare-body.py.
// The head and chest rise smoothly relative to the pelvis. All landmark
// tags are assigned in object space before depth testing, never on the back.
enum ScanBody {
  private struct Corner: Sendable {
    var x,y,z,nx,ny,nz:Double
  }
  private struct Model: Sendable {
    var vertices=[Corner]()
    var faces=[(Int,Int,Int)]()
  }
  private static let mesh: Model = {
    let bundle = Bundle.main
    // Command-line tools run from the source tree. Apps load only signed resources.
    let root = bundle.bundleURL.pathExtension == "app"
      ? bundle.resourceURL : URL(fileURLWithPath:"Resources",isDirectory:true)
    guard let path=root?.appendingPathComponent("Mannequin.bin") else {return Model()}
    guard let data=try? Data(contentsOf:path),data.count>=8,Array(data.prefix(4))==Array("GM01".utf8) else{return Model()}
    let a=[UInt8](data)
    func u(_ p:Int)->Int {Int(a[p])+Int(a[p+1])*256}
    func coord(_ p:Int)->Double {Double(Int16(bitPattern:UInt16(u(p))))/128}
    func axis(_ p:Int)->Double {Double(Int8(bitPattern:a[p]))/127}
    let size=u(4),total=u(6)
    guard size==12627,total==19754,a.count==8+9*size+6*total else{return Model()}
    var model=Model()
    model.vertices.reserveCapacity(size)
    for i in 0..<size {
      let p=8+i*9
      model.vertices.append(.init(x:coord(p),y:coord(p+2),z:coord(p+4),nx:axis(p+6),ny:axis(p+7),nz:axis(p+8)))
    }
    model.faces.reserveCapacity(total)
    for i in 0..<total {
      let p=8+size*9+i*6
      let f=(u(p),u(p+2),u(p+4))
      guard max(f.0,f.1,f.2)<size else{return Model()}
      model.faces.append(f)
    }
    return model
  }()
  private static func ease(_ v:Double)->Double {let x=min(1,max(0,v));return x*x*(3-2*x)}
  static func width(_ large:Bool)->Int {large ? 174:136}
  static func height(_ large:Bool)->Int {large ? 266:208}
  static func render(_ angle: Double, expansion: Double = 0,large:Bool=false,
                     sway:Double=0, lightHands:Bool=false, guide:Bool=false) -> [UInt8] {
    let cols=Self.width(large),rows=Self.height(large)
    let magnification=Double(rows)/208

    guard angle.isFinite,expansion.isFinite,!mesh.faces.isEmpty else {
      return [UInt8](repeating:0,count:cols*rows)
    }
    let c=cos(angle),s=sin(angle),air=max(0,min(1,expansion))
    let lean=sway.isFinite ? max(-1,min(1,sway)) : 0
    // Average four subpixels inside each lamp to soften the silhouette in motion.
    let width=2*cols,height=2*rows
    var pos=[Corner]()
    pos.reserveCapacity(mesh.vertices.count)
    for p in mesh.vertices {
      let ribs=ease((p.y-29)/15)*ease((88-p.y)/27)
      let lift=air*ease((89-p.y)/38)*ease((49-abs(p.x))/19)
      let chest=ribs*lift
      // Shift weight over planted feet. The upper body moves less than
      // one lamp width. Keep the hands on the same depth-tested surface.
      let x=p.x*(1+chest*(guide ? 0.072:0.024))+lean*ease((190-p.y)/148)
      let z=p.z+lift*0.19+chest*(0.62+0.057*p.z)
      let h=p.y-lift*(guide ? 1.70:0.88)-chest*(guide ? 1.1:0.38)
      let depth=z*c-x*s
      pos.append(.init(x:Double(cols)+0.5+2*magnification*(x*c+z*s),y:2*magnification*h+0.5,z:depth,
        nx:p.nx*c+p.nz*s,ny:p.ny,nz:p.nz*c-p.nx*s))
    }
    var image=[UInt8](repeating:0,count:width*height)
    var depth=[Double](repeating:-100,count:image.count)
    for (ia,ib,ic) in mesh.faces {
      let p=pos[ia],q=pos[ib],r=pos[ic]
      let x0=max(1,Int(ceil(min(p.x,q.x,r.x)))),x1=min(width-2,Int(floor(max(p.x,q.x,r.x))))
      let y0=max(1,Int(ceil(min(p.y,q.y,r.y)))),y1=min(height-2,Int(floor(max(p.y,q.y,r.y))))
      if x0>x1 || y0>y1 {continue}
      let ax=q.x-p.x,ay=q.y-p.y,bx=r.x-p.x,by=r.y-p.y,den=ax*by-ay*bx
      if abs(den)<0.000001 {continue}
      for y in y0...y1 {
        let dy=Double(y)-p.y
        for x in x0...x1 {
          let dx=Double(x)-p.x,u=(dx*by-dy*bx)/den,v=(dy*ax-dx*ay)/den,w=1-u-v
          if u < -0.000001 || v < -0.000001 || w < -0.000001 {continue}
          let i=y*width+x,d=p.z*w+q.z*u+r.z*v
          if d<=depth[i] {continue}
          depth[i]=d
          let nx=p.nx*w+q.nx*u+r.nx*v,ny=p.ny*w+q.ny*u+r.ny*v,nz=p.nz*w+q.nz*u+r.nz*v
          let left=mesh.vertices[ia],right=mesh.vertices[ib],end=mesh.vertices[ic]
          let vx=left.x*w+right.x*u+end.x*v
          let vz=left.z*w+right.z*u+end.z*v
          let h=left.y*w+right.y*u+end.y*v,a=abs(vx)
          // Broad key light, narrow reflected light and a soft rim keep the
          // sculpted surfaces legible in the six existing turquoise tones.
          let norm=1/max(0.001,sqrt(nx*nx+ny*ny+nz*nz))
          let lx=nx*norm,ly=ny*norm,lz=nz*norm
          let key=max(0,0.50*lz-0.62*lx-0.60*ly)
          let fill=max(0,0.15*lz+0.75*lx-0.47*ly)
          let rim=max(0,1-abs(lz))
          let edge=max(0,0.9*lx-0.24*ly-0.44*lz)
          let spec=max(0,0.86*lz-0.31*lx-0.40*ly)
          let fourth=spec*spec*spec*spec
          let light=0.53*key+0.08*fill+0.28*fourth*fourth*fourth+0.57*rim*rim+0.40*edge
          let level=min(6,1+Int(light*5.8))
          var mark=0
          if vz>8 && h>41 && h<70 && a<17 {
            let r2=vx*vx+(h-55)*(h-55)
            if r2<4.41 {mark=2}
            else if r2<10.56 {mark=3}
            else if r2<20.25 {mark=4}
            else if (h-55)*(h-55)/97+(a-9)*(a-9)/30<1 {mark=1}
          } else if h>193 {mark=5}
          else if lightHands && h>90 && a>43 {mark=6}
          image[i]=UInt8(level|(mark<<3))
        }
      }
    }
    var result=[UInt8](repeating:0,count:cols*rows)
    for y in 2..<(rows-2) {
      for x in 2..<(cols-2) {
        let top=2*y*width+2*x
        let q=image[top]|image[top+1]|image[top+width]|image[top+width+1]
        if q==0 {continue}
        var sum=0, tag:UInt8=0
        for offset in [0,1,width,width+1] {
          let i=top+offset
          let pixel=image[i]
          if pixel==0 {continue}
          let z=depth[i]
          let lit=Int(pixel&7)
          var level=lit
          if depth[i-1]<z-3 || depth[i+1]<z-3 || depth[i-width]<z-3 || depth[i+width]<z-3 {
            level=6
          } else {
            var cover=0
            for step in [-4,4,-4*width,4*width] where depth[i+step]>z+1.2 {cover+=1}
            // Bend horizontal lines around the actual visible surface, not
            // the bounding box. Sample the line at both subpixel heights so
            // it slides across the chest smoothly instead of flashing.
            let phase=(Double(i/width)*0.5+0.34*z*magnification)/4.5
            let stripe=max(0,1-abs(phase-phase.rounded())*5.0)
            let base=0.7+0.26*Double(lit)
            let light=base+stripe*(2.35+0.29*Double(lit))-Double(cover)*0.37
            level=min(6,max(1,Int(light.rounded())))
          }
          sum+=level
          let area=pixel>>3
          if area != 0 && (tag==0 || area<tag) {tag=area}
        }
        if sum>0 {
          result[y*cols+x]=UInt8(max(1,(sum+2)/4))|(tag<<3)
        }
      }
    }
    return result
  }
}
