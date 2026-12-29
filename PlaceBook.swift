import Foundation

/// The only saved coordinates are the two coarse places explicitly marked
/// by the user. No motion trace, address, calendar event or network is stored.
struct PlaceBook:Codable,Sendable,Equatable {
  enum Anchor:String,Codable,Sendable {case home,work}
  enum Context:String,Codable,Sendable {
    case moving,usualTrip,arrived
    var background:String {
      switch self {
      case .moving:return "电脑位置持续移动，手环保持连接，目的地未知。"
      case .usualTrip:return "手环随电脑移动，时段和出发地点与多次往返相近，可能在通勤。"
      case .arrived:return "电脑和手环刚完成一次常用地点间的移动，可能刚结束通勤。"
      }
    }
  }
  struct Spot:Codable,Sendable,Equatable {
    let lat:Double
    let lon:Double
    var valid:Bool {(-90...90).contains(lat) && (-180...180).contains(lon)}
    var approximate:Self {Spot(lat:(lat*1000).rounded()/1000,lon:(lon*1000).rounded()/1000)}
    func distance(_ other:Self)->Double {
      let k=Double.pi/180
      let y=sin((lat-other.lat)*k/2),x=sin((lon-other.lon)*k/2)
      let a=y*y+cos(lat*k)*cos(other.lat*k)*x*x
      return 12_742_000*asin(sqrt(max(0,min(1,a))))
    }
  }
  struct Trip:Codable,Sendable,Equatable {
    let from:Anchor
    let departed:Date
    let arrived:Date
  }
  var home:Spot?
  var work:Spot?
  var trips=[Trip]()
  func at(_ point:Spot)->Anchor? {
    if let home,point.distance(home)<=300{return .home}
    if let work,point.distance(work)<=300{return .work}
    return nil
  }
  mutating func label(_ place:Anchor,at point:Spot?)->Bool {
    let next=point?.approximate
    guard next?.valid != false else{return false}
    if let other=place == .home ? work:home,let next,next.distance(other)<700 {return false}
    if place == .home {home=next} else {work=next}
    trips=[];return true
  }
  mutating func record(_ trip:Trip,now:Date) {
    guard (120...7200).contains(trip.arrived.timeIntervalSince(trip.departed)),
          trip.arrived<=now,trip.departed>(trips.last?.arrived ?? .distantPast),
          home != nil,work != nil else{return}
    trips.removeAll{now.timeIntervalSince($0.departed)>28*86400}
    trips.append(trip)
    if trips.count>100 {trips.removeFirst(trips.count-100)}
  }
  func habitual(_ from:Anchor,at time:Date,zone:TimeZone)->Bool {
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    func minute(_ t:Date)->Int {c.component(.hour,from:t)*60+c.component(.minute,from:t)}
    var days=Set<Date>()
    for trip in trips where trip.from==from && trip.arrived<time &&
          (0...28*86400).contains(time.timeIntervalSince(trip.departed)) {
      let d=abs(minute(time)-minute(trip.departed))
      if min(d,1440-d)<=90 {days.insert(c.startOfDay(for:trip.departed))}
    }
    return days.count>=3
  }
}

/// Short-lived evidence scoped to a continuous, live connection. A Wi-Fi
/// position jump, a stale cached fix or a single departure has no destination.
struct PlaceTracker:Sendable {
  struct Fix:Sendable {
    let spot:PlaceBook.Spot
    let accuracy:Double
    let at:Date
    func fresh(_ now:Date)->Bool {
      spot.valid && (0...180).contains(accuracy) && (0...120).contains(now.timeIntervalSince(at))
    }
  }
  private var last:Fix?
  private var prior:Fix?
  private var knownHome:PlaceBook.Spot?
  private var knownWork:PlaceBook.Spot?
  // Changing a label cancels an in-flight trip, including an arrival cue.
  @discardableResult mutating func refreshAnchors(_ book:PlaceBook)->Bool {
    guard last != nil,knownHome != book.home || knownWork != book.work else{return false}
    reset();return true
  }
  private var origin:PlaceBook.Anchor?
  private var departed:Date?
  private var lastMovement:Date?
  private var movements=0
  private var arrivalTime:Date?
  private var probable=false
  private(set) var anchor:PlaceBook.Anchor?
  private(set) var destination:PlaceBook.Anchor?
  mutating func reset(){self=Self()}
  func markable(at now:Date)->PlaceBook.Spot? {
    guard let last,last.fresh(now),let prior,last.at.timeIntervalSince(prior.at)>=10,
          last.spot.distance(prior.spot)<max(110,(last.accuracy+prior.accuracy)*0.8) else{return nil}
    return last.spot.approximate
  }
  func context(at now:Date)->PlaceBook.Context? {
    guard let last,(0...240).contains(now.timeIntervalSince(last.at)) else{return nil}
    if let arrivalTime,(0...600).contains(now.timeIntervalSince(arrivalTime)),anchor != nil {return .arrived}
    guard let lastMovement,(0...240).contains(now.timeIntervalSince(lastMovement)),movements>=2 else{return nil}
    return probable ? .usualTrip:.moving
  }
  @discardableResult mutating func accept(_ next:Fix,at now:Date,zone:TimeZone,book:inout PlaceBook)->Bool {
    refreshAnchors(book)
    guard next.fresh(now) else{return false}
    if let last {
      let gap=next.at.timeIntervalSince(last.at)
      if gap<10 {return false}
      if gap>480 || next.spot.distance(last.spot)>gap*65+last.accuracy+next.accuracy {reset()}
    }
    knownHome=book.home;knownWork=book.work
    let location=book.at(next.spot)
    defer {prior=last;last=next}
    guard let last else{return true}
    let previous=book.at(last.spot)
    let distance=next.spot.distance(last.spot)
    let cutoff=max(240,1.3*(next.accuracy+last.accuracy))
    if let started=departed,next.at.timeIntervalSince(started)>7200 {
      origin=nil;departed=nil;movements=0;probable=false;destination=nil
    }
    if let known=location,previous==known,distance<240 {
      if let origin,origin != known,let departed,movements>=2,let lastMovement,
         next.at.timeIntervalSince(lastMovement)<=480,(120...7200).contains(next.at.timeIntervalSince(departed)) {
        book.record(.init(from:origin,departed:departed,arrived:next.at),now:now)
        arrivalTime=next.at
      }
      origin=known;self.departed=nil;anchor=known;movements=0;lastMovement=nil
      destination=nil;probable=false;return true
    }
    if location != anchor {anchor=nil;arrivalTime=nil}
    if let lastMovement,next.at.timeIntervalSince(lastMovement)>480 {
      // A long stop away from both places breaks a proposed commute.
      movements=0;probable=false;destination=nil
      if departed != nil {origin=nil;departed=nil}
    }
    if distance>=cutoff {
      if let prior,prior.spot.distance(next.spot)<cutoff {
        // Jump out and immediately back: typical indoor positioning drift.
        movements=0;lastMovement=nil;destination=nil;probable=false
        if location==origin {departed=nil}
        return true
      }
      if let origin,location != origin,departed==nil {departed=last.at}
      movements+=1;lastMovement=next.at
      if movements>=2,let origin,let departed,book.habitual(origin,at:departed,zone:zone) {
        probable=true;destination=origin == .home ? .work:.home
      }
    } else if let lastMovement,next.at.timeIntervalSince(lastMovement)>240 {
      destination=nil;probable=false
    }
    return true
  }
}
