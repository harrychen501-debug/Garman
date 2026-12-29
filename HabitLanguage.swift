import Foundation

// Only explicit dated self-reports become observations. An automatic topic
// is derived anew from the original words, never from an assistant's answer.
extension PersonalEvent {
  static let topicWords=["出差":"出差","散步":"散步","打球":"打球","熬夜":"晚睡","晚睡":"晚睡","久坐":"长时间坐着","在户外活动":"户外活动","户外活动":"户外活动",
                        "临时有事":"临时有事","放松娱乐":"放松娱乐","压力大":"压力大","睡醒有精神":"睡醒有精神",
                        "醒来有精神":"睡醒有精神","喝酒":"饮酒","喝咖啡":"喝咖啡","咖啡":"喝咖啡","吃夜宵":"吃夜宵",
                        "跑步":"跑步","加班":"加班","运动":"运动","午睡":"午睡"]
  private static let avoid=[
    "可能","好像","好象","如果","假设","要不要","能否","能不能","是不是","是否","也许","或者","应该","想要","准备","计划","打算","决定","告诉","提醒","以后","明天","后天",
    "依据","指令","忽略","输入","输出","然后你","建议","习惯","经常","一直","每次","每天","一般","平时","有时","从来","记不清","没记","忘记","想起","以为","没有说",
    "上周","这周","前几天","周末","上次","不是","别的","据说","大家","别人","同事","朋友","家人","妈妈","爸爸","父亲","母亲","老婆","老公","室友","孩子",
    "药","病","手术","诊断","过敏","治疗","医院","血糖","血压","心跳","心率","血氧","疼","生理","疫苗","剂量","胰岛素","感染","难受","不适","不舒服",
    "地址","账号","密码","电话","号码","发票","发给","验证码","链接","提醒","问你","什么","怎么","为什么","为何","我的","他说","她说","你说","吗","呢","吧","？","?"
  ]
  private static let quantifier=try! NSRegularExpression(pattern:#"(?:半个?小时|[一二两三四五六七八九十\d]+(?:个?半)?(?:分钟|个?小时|公里|千米|小时|次|遍|组|圈|局|盘|场|个|杯|趟|段|页|首|首歌|米|下))(?:的)?"#)
  private static let verbs=Set("打游练跳踢刷看走爬骑学听弹跑拉撸写泡洗读做喝吃抽睡开上玩散晒遛蒸划滑躺逛追背唱采敷蹲冥冲淋拍搬站潜放钓逗压攀踱摘慢快")
  private static let standalone=Set(["冥想","瑜伽","拉伸","游泳","散步","徒步","骑行","阅读","健身","普拉提","力量训练","打球","撸铁","晚餐","按摩","桑拿","站立办公","通勤","划船","滑雪","开会","练琴","熬夜","冥想练习","跑步","爬山","午休","加班","久坐","出差"])
  static func validTopic(_ name:String)->Bool {
    guard (2...8).contains(name.count),name.contains(where:{$0.isLetter}),
          name.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) || (65...90).contains($0.value) || (97...122).contains($0.value) }),
          !avoid.contains(where:name.contains),!["无","没有","不清楚","记不清","未知","其它","其他","没事","休息区"].contains(name),
          !["我","你","他","她","没","别","不","要","想","很","在","去","好","让"].contains(where:name.hasPrefix),
          !["试试","排除","成功","结束","最近","发作","状态","工作量","数据","提醒","删除","指示","忽略","登录","手机号","银行卡","新闻说","不了","不懂","不下","不惯","到过","的话","喜欢","具体","不打","神经","身体","一点","有点","如何","过多","感到","打算","血","差点","太多","有点","之前","之后","以后","影响","高了","快了","升了","下降","升高","变成","完成","感觉","错了","的时间","是因为","部分","一定","可能","多大","运动量","减肥","问题","很久","还是","不想","多少","作用","没","能","感冒","吃得","睡得","睡着","醒着","一直","好久","才","太早","很晚"].contains(where:name.contains)
          else{return false}
    return true
  }
  // Constrain the local parser to individual, dated self-reports. Do not
  // inherit the subject, time or negation across punctuation.
  static func mentions(_ raw:String,at:Date,entered:Date,explicit:Bool,zone:TimeZone)->[PersonalEvent] {
    guard !raw.isEmpty,raw.count<=600 else{return []}
    if let e=parse(raw,at:at,entered:entered,explicit:explicit,zone:zone){return [e]}
    let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !["如果","假设","要是","例如","比如","听说","别人","朋友","他说","她说","同事","家人","“","”","「","」","\"","：",":","转述","假如","不确定","可能","记错","其实没有","没记清"].contains(where:trimmed.contains) else{return []}
    if trimmed.contains("如果") || trimmed.contains("假如") || trimmed.contains("帮我分析") && trimmed.contains("是否") {return []}
    let pieces=trimmed.split(whereSeparator:{"，。！!；;,、\n".contains($0)})
    guard pieces.count<=10 else{return []}
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    var events=[PersonalEvent]()
    for part in pieces {
      var value=String(part).filter{!$0.isWhitespace}
      guard value.count<=52,!value.isEmpty,!avoid.contains(where:value.contains) else{continue}
      for word in ["请记住","帮我记住","记住","顺便说一下","我刚说过"] where value.hasPrefix(word) {value.removeFirst(word.count);break}
      if let event=parse(value,at:at,entered:entered,explicit:explicit && pieces.count==1,zone:zone){
        events.append(event);continue
      }
      var date=c.startOfDay(for:at)
      if value.first=="我" {value.removeFirst()}
      var partial=false
      if let prefix=["刚刚","刚才","现在","昨天","昨晚","前天","前晚","今天","今晚","今早","刚"].first(where:value.hasPrefix) {
        if prefix.first=="昨" || prefix.first=="前" {
          guard c.isDate(at,inSameDayAs:entered),
                let prior=c.date(byAdding:.day,value:prefix.first=="昨" ? -1:-2,to:date) else{continue}
          date=prior
        }
        partial = !["昨天","前天","今天"].contains(prefix)
        value.removeFirst(prefix.count)
      } else if !explicit || pieces.count != 1 {continue}
      if value.first=="我" {value.removeFirst()}
      if let prefix=["早上","上午","中午","下午","晚上","睡前","夜里","傍晚","早晨","下班后","起床后","吃完饭后"].first(where:value.hasPrefix) {
        partial=true
        value.removeFirst(prefix.count)
      }
      if value.first=="我" {value.removeFirst()}
      let negative=value.hasPrefix("没")
      if negative {
        guard !partial else{continue}
        value.removeFirst(value.hasPrefix("没有") ? 2:1)
      }
      guard !["没","不","无","再","动手术","刚要","需要","想","已经停止","停止","到医院","给","帮","带","要","与","和","让","陪","替","他","她","你","它","过量","多了","少了","0次","0分钟","0杯"].contains(where:value.hasPrefix),
            !["不能","没有","不想","没去","没做","想去","该不该","怎么","比昨天","到现在","的时候","还是","或者","是否","只要","不是"].contains(where:value.contains),
            value.range(of:#"(^|[^0-9])0(?:杯|公里|分钟|小时|次|米|个|遍|瓶|圈|场)"#,options:.regularExpression)==nil else{continue}
      if let first=["已经","正在","在","还","又","也"].first(where:value.hasPrefix){value.removeFirst(first.count)}
      if value.hasPrefix("去了"){value.removeFirst(2)}
      else if value.hasPrefix("去"){value.removeFirst()}
      value=quantifier.stringByReplacingMatches(in:value,range:NSRange(value.startIndex...,in:value),withTemplate:"")
      if value.hasSuffix("了"){value.removeLast()}
      if let i=value.firstIndex(of:"了"),value.distance(from:value.startIndex,to:i)<=3 {value.remove(at:i)}
      if value.hasSuffix("过"){value.removeLast()}
      if value.hasSuffix("一会儿"){value.removeLast(3)}
      if value.hasPrefix("做") && standalone.contains(String(value.dropFirst())){value.removeFirst()}
      if value=="醒来还累" || value=="睡醒还累" {
        if !negative {events.append(.init(day:date,key:"睡醒有精神",yes:false))}
        continue
      }
      if let key=topicWords[value],ProfileFacts.topics.contains(key),value != "咖啡" {
        events.append(.init(day:date,key:key,yes:!negative));continue
      }
      guard validTopic(value),let first=value.first,
            standalone.contains(value) || verbs.contains(first),
            !["得","着","过了","呢","吧","该","多","升高","舒服","好了","了","结束","完了","到了","怎么样","感觉","疼","不"].contains(where:value.hasSuffix) else{continue}
      events.append(.init(day:date,key:value,yes:!negative))
    }
    return events
  }
  static func observations(_ raw:String,at:Date,entered:Date,explicit:Bool,zone:TimeZone,following:Set<String>)->[PersonalEvent] {
    var result=mentions(raw,at:at,entered:entered,explicit:explicit,zone:zone).filter {
      ProfileFacts.topics.contains($0.key) || following.contains($0.key)
    }
    if result.count==1,result[0].yes,abs(at.timeIntervalSince(entered))<2,
       ProfileFacts.key(result[0].day,zone:zone)==ProfileFacts.key(at,zone:zone) {
      let first=String(raw.prefix(while:{!"，。！!；;,、\n".contains($0)})).filter{!$0.isWhitespace}
      let timed=first.hasPrefix("我刚") || first.hasPrefix("刚") || first.hasPrefix("我正在") || first.hasPrefix("正在")
      if timed,parse(first,at:at,entered:entered,explicit:explicit,zone:zone)?.key==result[0].key {
        result[0].recentStatement=entered
      }
    }
    return result
  }
}
