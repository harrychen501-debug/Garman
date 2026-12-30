import AppKit
import CoreGraphics
import EventKit
import CoreLocation
import Foundation

/// User-selected sources. No global event tap, page, window, application,
/// keyboard contents, event titles, invitees or route traces are retained.
@MainActor final class ProfileSources:NSObject,ObservableObject {
  static let shared=ProfileSources()
  @Published private(set) var revision=0
  @Published private(set) var notice=""
  @Published private(set) var automaticStatus=""
  @Published private(set) var conversationRevision=0
  private let analyst=BackgroundAnalysis()
  private var location:CLLocationManager?
  private var placeTrack=PlaceTracker()
  private var requestedLocation:Date?
  private var placeLink:Date?
  private var lastPosition=Date.distantPast
  private var retry:Task<Void,Never>?
  @Published private(set) var placeNotice=""
  @Published private(set) var canMark=false
  private weak var model:AppModel?
  private var clock:Timer?
  private var idleCheck:Timer?
  private var breakObservers=[NSObjectProtocol]()
  // Updated by the same per-band refresh as the screen-time switch. Only the
  // opt-in is cached. Lock state and idle time are checked on each new count.
  private var screenOptIn: Bool?
  func stepTarget(for key:String) -> StepFeedback.Target? {
    guard actual==key, device==key, let screenOptIn else{return nil}
    return StepFeedback.target(enabled:screenOptIn,awake:Self.screenAvailable,
      idle:Self.idleSeconds,limit:TimeInterval(ProfileDay.idleLimit*60))
  }

  private func breakScreenUse() {
    idleCheck?.invalidate();idleCheck=nil
    guard let store,actual==device,let f=try? store.facts(),f.mac else{return}
    let stamp=Date()
    let current=ProfileFacts.key(stamp)
    let prior=ProfileFacts.key(Calendar.current.startOfDay(for:stamp).addingTimeInterval(-1))
    let key=f.days[current]?.measuredAt != nil ? current:prior
    guard f.days[key]?.continuous != nil else{return}
    if (try? store.updateFacts({$0.days[key]?.endUse()})) != nil {revision &+= 1}
  }
  // Daily totals still use minute bins. End a run at the actual input
  // deadline, not at the sixth tick of an out-of-phase minute timer.
  private func checkIdle(_ device:String) {
    guard device==self.device,actual==device,let store,(try? store.facts().mac)==true else{
      idleCheck?.invalidate();idleCheck=nil;return
    }
    guard Self.screenAvailable,let idle=Self.idleSeconds else{breakScreenUse();return}
    let remaining=Double(ProfileDay.idleLimit*60)-idle
    guard remaining>0 else{breakScreenUse();return}
    if let check=idleCheck,check.isValid,check.fireDate.timeIntervalSinceNow<=remaining+0.1 {return}
    idleCheck?.invalidate()
    let check=Timer(timeInterval:max(0.1,remaining),repeats:false){[weak self] _ in
      Task { @MainActor in self?.checkIdle(device) }
    }
    idleCheck=check
    RunLoop.main.add(check,forMode:.common)
  }
  private func stopScreenObservers() {
    let center=NSWorkspace.shared.notificationCenter
    for observer in breakObservers {center.removeObserver(observer)}
    breakObservers=[]
  }
  private var device:String?
  private var store:ConversationStore?
  private var lastCalendar=Date.distantPast
  @Published private(set) var weatherLocationNotice=""
  private var weatherLocation:WeatherLocation?
  private var lastForecast=Date.distantPast
  private var forecast:Task<Void,Never>?
  private var request=UUID()
  private static let weatherError="天气暂时没取到，稍后会再试。"
  private lazy var events=EKEventStore()
  func attach(_ owner:AppModel) {
    guard !owner.preview else{return}
    model=owner
    analyst.onState={ [weak self] status,added in
      self?.automaticStatus=status
      if added {self?.conversationRevision &+= 1}
    }
    clock?.invalidate()
    stopScreenObservers()
    let center=NSWorkspace.shared.notificationCenter
    for event in [NSWorkspace.screensDidSleepNotification,NSWorkspace.willSleepNotification,
                  NSWorkspace.sessionDidResignActiveNotification] {
      breakObservers.append(center.addObserver(forName:event,object:nil,queue:.main){[weak self] _ in
        Task { @MainActor in self?.breakScreenUse() }
      })
    }
    // Fire well inside the minute so timer coalescing cannot skip a minute boundary.
    let next=Date(timeIntervalSince1970:floor((Date().timeIntervalSince1970-18)/60)*60+78)
    let timer=Timer(fire:next,interval:60,repeats:true){[weak self] _ in
      Task{@MainActor in self?.refresh()}
    }
    timer.tolerance=3
    RunLoop.main.add(timer,forMode:.common)
    clock=timer
    refresh()
  }
  func detach() {
    stopScreenObservers();breakScreenUse()
    clock?.invalidate();clock=nil;forecast?.cancel();forecast=nil
    idleCheck?.invalidate();idleCheck=nil
    endWeatherLocation();endLocations();analyst.reset();analyst.onState=nil
    screenOptIn=nil;store=nil;device=nil;model=nil
  }
  private var actual:String? {
    guard let model,!model.preview,!model.isMaintainingLocalStorage,!model.isClearingReadingHistory
    else{return nil}
    return model.bluetooth.reviewArchiveID
  }
  // A minutes counter only. There is no event tap and no recording permission.
  static var screenAvailable:Bool {
    guard let session=CGSessionCopyCurrentDictionary() as? [String:Any],
          session[kCGSessionOnConsoleKey] as? Bool==true,
          session[kCGSessionLoginDoneKey] as? Bool==true,
          session["CGSSessionScreenIsLocked"] as? Bool != true else{return false}
    return NSScreen.screens.contains { screen in
      guard let id=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else{return false}
      return CGDisplayIsAsleep(id.uint32Value)==0
    }
  }
  private static var idleSeconds:TimeInterval? {
    let actions:[CGEventType]=[.mouseMoved,.leftMouseDown,.rightMouseDown,.scrollWheel,.keyDown,.leftMouseDragged,.otherMouseDown]
    return actions.compactMap {type->TimeInterval? in
      let gap=CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:type)
      return gap.isFinite && gap>0 ? gap:nil
    }.min()
  }
  static func interacted(within seconds:TimeInterval)->Bool {
    guard let gap=idleSeconds else{return false}
    return gap<seconds
  }
  func refresh(force:Bool=false) {
    let key=actual
    if key != device {
      screenOptIn=nil
      idleCheck?.invalidate();idleCheck=nil
      endWeatherLocation();endLocations();analyst.reset()
      request=UUID();forecast?.cancel();forecast=nil;store=nil;device=key
      lastCalendar = .distantPast;lastForecast = .distantPast;notice=""
    }
    guard let key else{return}
    let now=Date(),zone=TimeZone.current,day=ProfileFacts.key(now)
    do {
      if store==nil {
        let file=AppPaths.root.appendingPathComponent("Conversations").appendingPathComponent(key+".sqlite")
        guard FileManager.default.fileExists(atPath:file.path) else{return}
        store=try ConversationStore(root:AppPaths.root,device:key)
      }
      guard let store else{return}
      let saved=try store.facts()
      if screenOptIn != saved.mac { model?.bandMotion.clearCue() }
      screenOptIn=saved.mac
      if force {notice=""}
      if saved.mac {checkIdle(key)} else {idleCheck?.invalidate();idleCheck=nil}
      let plan=saved.calendar && (force || now.timeIntervalSince(lastCalendar)>900)
      var calendarDays=[String:Int]()
      if plan {
        lastCalendar=now
        if EKEventStore.authorizationStatus(for:.event) == .fullAccess {
          var c=Calendar(identifier:.gregorian);c.timeZone=zone
          let since=c.date(byAdding:.day,value:-6,to:c.startOfDay(for:now))!
          let query=events.predicateForEvents(withStart:since,end:now,calendars:nil)
          let slots=events.events(matching:query).compactMap{ event ->DateInterval? in
            guard !event.isAllDay,event.status != .canceled,event.availability != .free,
                  let a=event.startDate,let b=event.endDate,b>a else{return nil}
            return DateInterval(start:a,end:b)
          }
          for n in 0...6 {
            let date=c.date(byAdding:.day,value:-n,to:now)!
            let day=ReviewWindow(containing:date,timeZone:zone)
            calendarDays[ProfileFacts.key(date)]=ProfileDay.plannedTime(slots,in:day,until:now)
          }
        } else {notice="日历没有读取权限，已停止读取。"}
      }
      if saved.mac || plan {
        let visible=saved.mac && Self.screenAvailable
        let active=visible && Self.interacted(within:60)
        _=try store.updateFacts{facts in
          if facts.mac && saved.mac {
            let lastDay=ProfileFacts.key(ReviewWindow(containing:now,timeZone:zone).start.addingTimeInterval(-1),zone:zone)
            let prior=facts.days[lastDay]
            for k in Array(facts.days.keys) where k != day && facts.days[k]?.recentChecks != nil {
              facts.days[k]?.recentChecks=nil;facts.days[k]?.recentUse=nil
            }
            facts.days[day,default:ProfileDay()].observe(at:now,zone:zone,usingMac:active,unlocked:visible,previousDay:prior)
          }
          if facts.calendar && plan {
            if calendarDays.isEmpty {
              facts.calendar=false;for id in Array(facts.days.keys) {facts.days[id]?.planned=nil}
            } else {
              for (d,n) in calendarDays {facts.days[d,default:ProfileDay()].planned=n}
            }
          }
        }
        revision &+= 1
      }
      if saved.usesPlaces==true,placeTrack.refreshAnchors(saved.places ?? PlaceBook()) {
        canMark=false;placeNotice="";lastPosition = .distantPast
      }
      updatePlaces(saved.usesPlaces==true,at:now)
      if let model {
        do {
          let context=placeLink != nil && eligibleLink==placeLink ? placeTrack.context(at:now):nil
          try analyst.evaluate(model:model,device:key,db:store,facts:saved,now:now,zone:zone,travel:context)
        } catch {automaticStatus="主动分析暂时不可用。"}
      }
      if saved.followWeather==true {
        requestWeatherLocation(for:key)
        guard weatherLocation?.hasCity==true else{
          request=UUID();forecast?.cancel();forecast=nil;return
        }
      } else if weatherLocation != nil {endWeatherLocation()}
      guard let city=saved.city,city.valid else{forecast?.cancel();forecast=nil;request=UUID();return}
      if force {forecast?.cancel();forecast=nil;request=UUID()}
      guard forecast==nil,force || now.timeIntervalSince(lastForecast)>=1800 else{return}
      let token=UUID();request=token;lastForecast=now
      forecast=Task { [weak self] in
        defer {if self?.request==token {self?.forecast=nil}}
        do {
          let result=try await ProfileWeatherService.current(city)
          guard let self,self.actual==key,self.request==token,!Task.isCancelled else{return}
          try store.updateFacts{facts in
            guard facts.city==city,facts.followWeather==saved.followWeather else{return}
            facts.days[ProfileFacts.key(result.stamp),default:ProfileDay()].weather=result
          }
          if self.notice==Self.weatherError {self.notice=""}
          self.revision &+= 1
        } catch {
          if !Task.isCancelled,self?.actual==key,self?.request==token {self?.notice=Self.weatherError}
        }
      }
    } catch {notice="本机档案暂时不可用。"}
  }
  private func endWeatherLocation() {
    weatherLocation?.stop();weatherLocation=nil;weatherLocationNotice=""
  }
  func requestWeatherLocation(for key:String,interactive:Bool=false) {
    guard actual==key,device==key,let store,(try? store.facts().followWeather)==true else{return}
    if weatherLocation==nil {
      weatherLocation=WeatherLocation { [weak self] place,note in
        guard let self,self.actual==key,self.device==key,let current=try? store.facts(),current.followWeather==true else{return}
        self.weatherLocationNotice=note
        guard let place else {
          if self.weatherLocation?.hasCity != true {self.request=UUID();self.forecast?.cancel();self.forecast=nil}
          return
        }
        if current.city==place {
          if Date().timeIntervalSince(self.lastForecast)>=1800 {self.refresh()}
          return
        }
        do {
          try store.updateFacts{facts in
            guard facts.followWeather==true else{return}
            facts.city=place
            facts.days[ProfileFacts.key(Date())]?.weather=nil
          }
          self.revision &+= 1
          self.refresh(force:true)
        } catch {self.weatherLocationNotice="城市未保存，稍后再试。"}
      }
    }
    weatherLocation?.update(interactive:interactive)
  }
  func requestCalendar() async ->Bool {
    do {return try await events.requestFullAccessToEvents()}
    catch {return false}
  }
}

// Independent of journey tracking. A location fix never reaches the
// conversation, route store or weather API. Only a rounded city area survives.
@MainActor private final class WeatherLocation:NSObject,@preconcurrency CLLocationManagerDelegate {
  private let manager=CLLocationManager()
  private let geocoder=CLGeocoder()
  private var last=Date.distantPast
  private var waiting=false
  private var token=UUID()
  private var enabled=true
  private(set) var hasCity=false
  private let answer:(ProfilePlace?,String)->Void
  init(answer:@escaping (ProfilePlace?,String)->Void) {
    self.answer=answer
    super.init()
    manager.desiredAccuracy=kCLLocationAccuracyKilometer
    manager.delegate=self
  }
  func stop() {
    enabled=false;hasCity=false;token=UUID();manager.delegate=nil;manager.stopUpdatingLocation()
    geocoder.cancelGeocode();waiting=false
  }
  func update(interactive:Bool) {
    guard enabled else{return}
    switch manager.authorizationStatus {
    case .notDetermined:
      if interactive {manager.requestWhenInUseAuthorization()}
      answer(nil,"允许定位后自动识别城市，也可以直接搜索。")
    case .denied,.restricted:
      waiting=false;hasCity=false;token=UUID();geocoder.cancelGeocode()
      answer(nil,"定位已关闭。可手动选城市，或在系统设置中允许定位。")
    default:
      let elapsed=Date().timeIntervalSince(last)
      if waiting && elapsed<45 {return}
      guard interactive || elapsed<0 || elapsed>=1800 || waiting else{return}
      waiting=true;last=Date();token=UUID()
      answer(nil,"正在识别城市…")
      manager.requestLocation()
    }
  }
  func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
    if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {last = .distantPast}
    update(interactive:false)
  }
  func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
    guard enabled,waiting else{return}
    waiting=false;last=Date().addingTimeInterval(-1500)
    answer(nil,"暂时没有定位到城市，稍后自动重试。")
  }
  func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
    guard enabled,waiting else{return}
    waiting=false
    guard let fix=locations.last,(0...20000).contains(fix.horizontalAccuracy),
          (-10...600).contains(Date().timeIntervalSince(fix.timestamp)),
          let area=ProfilePlace.area(named:"当地",latitude:fix.coordinate.latitude,longitude:fix.coordinate.longitude) else{
      last=Date().addingTimeInterval(-1500)
      answer(nil,"这次定位不够准确，稍后自动重试。");return
    }
    let id=token
    Task { @MainActor [weak self] in
      guard let self,self.enabled,self.token==id else{return}
      let mark=try? await self.geocoder.reverseGeocodeLocation(fix).first
      guard self.enabled,self.token==id else{return}
      var city=area
      if let label=mark?.locality ?? mark?.subAdministrativeArea ?? mark?.administrativeArea,!label.isEmpty {
        city.name=String(label.prefix(64))
      }
      self.hasCity=true
      self.answer(city,"")
    }
  }
}

private final class ProfileNoRedirect:NSObject,URLSessionTaskDelegate {
  func urlSession(_ session:URLSession,task:URLSessionTask,
                  willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,
                  completionHandler:@escaping (URLRequest?)->Void) {
    completionHandler(nil)
  }
}

enum ProfileWeatherService {
  private static func read(_ address:String, query:[String:String]) async throws ->Data {
    guard var url=URLComponents(string:address) else{throw URLError(.badURL)}
    url.queryItems=query.map{URLQueryItem(name:$0.key,value:$0.value)}
    guard let link=url.url else{throw URLError(.badURL)}
    let config=URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource=15;config.httpShouldSetCookies=false
    config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.urlCache=nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session=URLSession(configuration:config,delegate:ProfileNoRedirect(),delegateQueue:nil)
    defer{session.finishTasksAndInvalidate()}
    let (data,response)=try await session.data(from:link)
    guard (response as? HTTPURLResponse)?.statusCode==200,response.url==link,data.count<256_000 else{throw URLError(.badServerResponse)}
    return data
  }
  static func search(_ name:String) async throws ->[ProfilePlace] {
    struct City:Decodable {let name:String;let admin1:String?;let country:String?;let latitude:Double;let longitude:Double}
    struct Response:Decodable {let results:[City]?}
    let data=try await read("https://geocoding-api.open-meteo.com/v1/search",query:["name":String(name.prefix(40)),"count":"6","language":"zh"])
    let places=try JSONDecoder().decode(Response.self,from:data)
    var found=Set<String>()
    return (places.results ?? []).compactMap{item in
      var names=[item.name]
      for n in [item.admin1,item.country].compactMap({$0}) where !names.contains(n) {names.append(n)}
      let place=ProfilePlace(name:String(names.joined(separator:" · ").prefix(36)),
                  latitude:(item.latitude*10).rounded()/10,longitude:(item.longitude*10).rounded()/10)
      return place.valid && found.insert(place.id).inserted ? place:nil
    }
  }
  static func current(_ city:ProfilePlace)async throws ->ProfileWeather {
    guard city.valid,let city=ProfilePlace.area(named:city.name,latitude:city.latitude,longitude:city.longitude) else{throw URLError(.badURL)}
    let data=try await read("https://api.open-meteo.com/v1/forecast",query:["latitude":String(city.latitude),
      "longitude":String(city.longitude),"current":"temperature_2m,relative_humidity_2m,weather_code","timeformat":"unixtime"])
    return try decode(data,now:Date())
  }
  static func decode(_ data:Data,now:Date)throws->ProfileWeather {
    struct Point:Decodable {let temperature_2m:Double;let relative_humidity_2m:Int;let time:Double;let weather_code:Int?}
    struct Response:Decodable {let current:Point}
    let item=try JSONDecoder().decode(Response.self,from:data).current
    let stamp=Date(timeIntervalSince1970:item.time)
    guard (-100...80).contains(item.temperature_2m),(0...100).contains(item.relative_humidity_2m),
          (0...7200).contains(now.timeIntervalSince(stamp)) else{throw URLError(.cannotDecodeContentData)}
    return ProfileWeather(stamp:stamp,celsius:item.temperature_2m,humidity:item.relative_humidity_2m,code:item.weather_code)
  }
}

// Location is requested only after an explicit action in Sources. Connection
// identity and a fresh watch pulse are checked both before and after each fix.
extension ProfileSources:@preconcurrency CLLocationManagerDelegate {
  func tripContext(for owner:AppModel,now:Date)->PlaceBook.Context? {
    guard model===owner,let placeLink,eligibleLink==placeLink,let store,
          (try? store.facts().usesPlaces)==true else{return nil}
    return placeTrack.context(at:now)
  }
  private var eligibleLink:Date? {
    guard let model,!model.preview,let device,actual==device,
          model.bluetooth.isConnected,model.bluetooth.bandArchiveID==device,let since=model.bluetooth.connectedSince,
          let pulse=model.metrics[.heartRate],pulse.origin == .watch,pulse.timestampIsMeasurement != false,
          pulse.timestamp>=since,(30...225).contains(pulse.value),
          (0...120).contains(Date().timeIntervalSince(pulse.timestamp)) else{return nil}
    return since
  }
  private func endLocations() {
    location?.delegate=nil;location?.stopUpdatingLocation();location=nil
    retry?.cancel();retry=nil;requestedLocation=nil;placeLink=nil;placeTrack.reset()
    canMark=false;placeNotice="";lastPosition = .distantPast
  }
  func allowPlaces(for key:String) {
    guard key==actual,key==device,let store,(try? store.facts().usesPlaces)==true else{return}
    updatePlaces(true,at:Date(),interactive:true)
  }
  func markPlace(_ tag:PlaceBook.Anchor,for key:String) {
    guard key==actual,key==device,let store,let link=eligibleLink,link==placeLink,
          let spot=placeTrack.markable(at:Date()) else{
      placeNotice="需要手环连接，并在这里停留片刻。"
      allowPlaces(for:key);return
    }
    do {
      var saved=false
      try store.updateFacts { f in
        guard f.usesPlaces==true else{return}
        var book=f.places ?? PlaceBook()
        saved=book.label(tag,at:spot)
        if saved {f.places=book}
      }
      if saved {placeTrack.reset();canMark=false;revision &+= 1;placeNotice="地点已保存在本机。"}
      else {placeNotice="两个地点太近，Mac 定位很难区分。"}
    } catch {placeNotice="没有保存成功。"}
  }
  private func updatePlaces(_ enabled:Bool,at now:Date,interactive:Bool=false) {
    guard enabled,actual != nil else{
      if location != nil || !placeNotice.isEmpty {endLocations()}
      return
    }
    if location==nil {
      let manager=CLLocationManager()
      location=manager;manager.desiredAccuracy=kCLLocationAccuracyHundredMeters;manager.delegate=self
    }
    guard let manager=location else{return}
    switch manager.authorizationStatus {
    case .notDetermined:
      if interactive {manager.requestWhenInUseAuthorization()}
      placeNotice="点「允许定位」，在系统提示里允许 Garman 访问位置。";return
    case .restricted,.denied:
      placeTrack.reset();canMark=false;placeLink=nil
      placeNotice="定位已关闭。可在系统设置的「隐私与安全性 → 定位服务」中允许 Garman。";return
    default:break
    }
    guard let since=eligibleLink else{
      requestedLocation=nil;placeLink=nil;placeTrack.reset();canMark=false
      placeNotice="等手环连上、有新心率时再识别。";return
    }
    if since != placeLink {
      requestedLocation=nil;placeLink=since;placeTrack.reset();lastPosition = .distantPast;canMark=false
    }
    if let pending=requestedLocation,now.timeIntervalSince(pending)<45 {return}
    if canMark && placeTrack.markable(at:now)==nil {canMark=false}
    guard interactive || now.timeIntervalSince(lastPosition)>=100 else{return}
    requestedLocation=now;lastPosition=now
    if interactive {
      placeNotice="正在确认位置，请在这里稍停片刻。";retry?.cancel()
      retry=Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds:16_000_000_000)
        guard !Task.isCancelled,let self,let store=self.store,(try? store.facts().usesPlaces)==true,
              self.placeLink==since,self.eligibleLink==since,!self.canMark,self.requestedLocation==nil else{return}
        self.lastPosition = .distantPast;self.updatePlaces(true,at:Date())
      }
    }
    manager.requestLocation()
  }
  func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
    guard manager===location,let store,(try? store.facts().usesPlaces)==true,actual==device else{return}
    let allowed=manager.authorizationStatus
    if allowed == .denied || allowed == .restricted {placeTrack.reset();canMark=false;placeLink=nil}
    updatePlaces(true,at:Date())
  }
  func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
    guard manager===location,requestedLocation != nil else{return}
    requestedLocation=nil
    guard let since=eligibleLink,since==placeLink,let store,let result=locations.last,
          result.timestamp>=since,let facts=try? store.facts(),facts.usesPlaces==true else{return}
    var book=facts.places ?? PlaceBook()
    let now=Date()
    let fix=PlaceTracker.Fix(spot:.init(lat:result.coordinate.latitude,lon:result.coordinate.longitude),
                            accuracy:result.horizontalAccuracy,at:result.timestamp)
    guard placeTrack.accept(fix,at:now,zone:.current,book:&book) else{
      canMark=false;placeNotice="这次位置不够准确，稍后再识别。";return
    }
    canMark=placeTrack.markable(at:now) != nil
    placeNotice=canMark ? "已确认当前地点，可以标记。":"再取得一次稳定的位置就能标记。"
    if facts.places?.trips != book.trips && !book.trips.isEmpty {
      do {
        try store.updateFacts {value in
          if value.usesPlaces==true,value.places==facts.places {value.places=book}
        }
        revision &+= 1
      } catch {placeNotice="本次移动没有保存。"}
    }
  }
  func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
    guard manager===location else{return}
    requestedLocation=nil;canMark=false;placeNotice="本次没取得可靠位置，稍后再试。"
  }
}

extension AppModel {
  @MainActor func currentTrip(_ now:Date)->PlaceBook.Context? {
    ProfileSources.shared.tripContext(for:self,now:now)
  }
}
