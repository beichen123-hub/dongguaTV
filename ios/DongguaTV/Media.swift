import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Title: Codable, Identifiable, Hashable {
    let source: String
    let key: String
    let name: String
    let cover: String
    let provider: String
    let note: String
    var id: String { source.count.description + ":" + source + key }
    var image: URL? { MediaAPI.secureURL(cover) }

    enum CodingKeys: String, CodingKey {
        case source = "site_key", key = "vod_id", name = "vod_name", cover = "vod_pic"
        case provider = "site_name", note = "vod_remarks"
    }

    init(source: String, key: String, name: String, cover: String, provider: String, note: String) {
        self.source = source; self.key = key; self.name = name
        self.cover = cover; self.provider = provider; self.note = note
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        source = values.text(.source); key = values.text(.key)
        name = values.text(.name); cover = values.text(.cover)
        provider = values.text(.provider); note = values.text(.note)
    }
}

extension KeyedDecodingContainer {
    func text(_ key: Key) -> String {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let n = try? decode(Int64.self, forKey: key) { return String(n) }
        return ""
    }
}

struct VideoDetail: Decodable {
    let name: String
    let cover: String
    let summary: String
    let sourceTags: String
    let links: String

    enum CodingKeys: String, CodingKey {
        case name = "vod_name", cover = "vod_pic", summary = "vod_content"
        case sourceTags = "vod_play_from", links = "vod_play_url"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = values.text(.name); cover = values.text(.cover)
        summary = values.text(.summary).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        sourceTags = values.text(.sourceTags); links = values.text(.links)
    }

    var lines: [VideoLine] {
        let names = sourceTags.components(separatedBy: "$$$")
        return links.components(separatedBy: "$$$").enumerated().compactMap { index, spec in
            let episodes = spec.split(separator: "#").enumerated().compactMap { item -> Episode? in
                let parts = item.element.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
                let raw = String(parts.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let url = MediaAPI.secureURL(raw), ["m3u8", "mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) else { return nil }
                let label = parts.count > 1 ? String(parts[0]) : "播放"
                return Episode(id: String(index) + "-" + String(item.offset), name: label, url: url)
            }
            guard !episodes.isEmpty else { return nil }
            let name = names.indices.contains(index) && !names[index].isEmpty ? names[index] : "线路 " + String(index + 1)
            return VideoLine(id: index, name: name, episodes: episodes)
        }
    }
}

struct VideoLine: Identifiable { let id: Int; let name: String; let episodes: [Episode] }
struct Episode: Identifiable { let id: String; let name: String; let url: URL }

enum MediaError: LocalizedError {
    case http(Int), invalid, unavailable
    var errorDescription: String? {
        switch self {
        case .http(let status): return "服务器暂不可用（HTTP " + String(status) + "）。"
        case .invalid: return "服务器返回了无法读取的数据。"
        case .unavailable: return "这条片源暂未提供 iPhone 可直接播放的 HTTPS 视频。"
        }
    }
}

struct MediaAPI {
    let origin: URL
    init(origin: URL = URL(string: "https://tv.bcpan.icu")!) { self.origin = origin }

    static func secureURL(_ raw: String) -> URL? {
        guard let bits = URLComponents(string: raw), bits.scheme?.lowercased() == "https",
              let host = bits.host, !host.isEmpty, bits.user == nil, bits.password == nil else { return nil }
        return bits.url
    }

    func endpoint(_ path: String, _ query: [URLQueryItem] = []) throws -> URL {
        guard var bits = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              bits.scheme?.lowercased() == "https",
              let host = bits.host, !host.isEmpty, bits.user == nil, bits.password == nil else { throw MediaError.invalid }
        bits.path = "/api/" + path; bits.queryItems = query.isEmpty ? nil : query; bits.fragment = nil
        guard let url = bits.url else { throw MediaError.invalid }
        return url
    }

    private func load<T: Decodable>(_ path: String, _ query: [URLQueryItem], as type: T.Type) async throws -> T {
        var request = URLRequest(url: try endpoint(path, query), timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw MediaError.invalid }
        guard 200..<300 ~= response.statusCode else { throw MediaError.http(response.statusCode) }
        do { return try JSONDecoder().decode(type, from: data) } catch { throw MediaError.invalid }
    }

    func hot() async throws -> [Title] { try await titles("hot", []) }
    func search(_ query: String) async throws -> [Title] { try await titles("search", [.init(name:"wd", value:query)]) }
    private func titles(_ path: String, _ query: [URLQueryItem]) async throws -> [Title] {
        struct Envelope: Decodable { let list: [Title] }
        let out = try await load(path, query, as: Envelope.self)
        var seen = Set<String>()
        return out.list.filter { !$0.source.isEmpty && !$0.key.isEmpty && !$0.name.isEmpty && seen.insert($0.id).inserted }
    }

    func detail(_ title: Title) async throws -> VideoDetail {
        struct Envelope: Decodable {
            var titles: [VideoDetail]?
            enum CodingKeys: String, CodingKey { case list, data }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                titles = (try? c.decode([VideoDetail].self, forKey: .list)) ?? (try? c.decode([VideoDetail].self, forKey: .data))
            }
        }
        let value = try await load("detail", [.init(name:"site_key", value:title.source), .init(name:"id", value:title.key)], as: Envelope.self)
        guard let detail = value.titles?.first else { throw MediaError.unavailable }
        return detail
    }
}

struct CatalogEntry: Decodable, Identifiable {
    let id: Int
    let name: String
    let poster: String
    let year: String
    var artworkURL: URL? {
        guard poster.range(of: #"^/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return nil }
        return MediaAPI.secureURL("https://daili.smdhb.com/t/p/w342" + poster)
    }
}

enum HomeCatalog {
    enum Group: String, CaseIterable { case movies, series, animation, chinese, asian }
    static func entries(_ group: Group) -> [CatalogEntry] { shelves[group.rawValue] ?? [] }
    private static let shelves: [String: [CatalogEntry]] =
        (try? JSONDecoder().decode([String: [CatalogEntry]].self, from: Data(snapshot.utf8))) ?? [:]
    // Snapshot of the same TMDB lists used on Android, selected on 2026-12-09.
    // Bundled so Discovery is available even when the metadata proxy is down.
    private static let snapshot = #"""
{"movies":[{"id":1003596,"name":"复仇者联盟5","poster":"/8vLatLOSrVS5nyljHw6lBWA5aBu.jpg","year":"2026"},{"id":1400940,"name":"泥面人","poster":"/8AKvV4bJsfUBUZ7cgW41iv3EYaG.jpg","year":"2026"},{"id":1170608,"name":"沙丘3","poster":"/KDlLzHTTE7vjplaXT5SfRZahwZ.jpg","year":"2026"},{"id":1137888,"name":"丢失的圣诞礼物","poster":"/f3NfaHrYoLlPpMMIoI5DkPdtkhY.jpg","year":"2026"},{"id":1437511,"name":"如何干一票大的","poster":"/qAoG1zAfc3Phd0u4A6TY2JjikyW.jpg","year":"2026"},{"id":791523,"name":"荒野丛林","poster":"/akNZ99hHnUHy7V25GHykEzpeL4d.jpg","year":"2026"},{"id":1368337,"name":"奥德赛","poster":"/Aj0Uykxj0vhwVsyrRJka0aM3SP1.jpg","year":"2026"},{"id":1379537,"name":"画廊主","poster":"/gxoL76u7JPmwbcz55zoLzN257x7.jpg","year":"2026"},{"id":969681,"name":"蜘蛛侠：崭新之日","poster":"/9zFVOpQ0QSg0pOHQdFtNj7NDamp.jpg","year":"2026"},{"id":1255833,"name":"鲸口脱险","poster":"/yWHIxYJII7fRpbgZZVEUk7uxDZs.jpg","year":"2026"},{"id":1078446,"name":"暴力之夜2","poster":"/sjcfwR731f5dqeeIqOt60xO1Ukz.jpg","year":"2026"},{"id":1300968,"name":"饥饿游戏：收获日出","poster":"/r47dh8cGfgJ7yCq07oBY7bS1sKs.jpg","year":"2026"},{"id":858035,"name":"克拉拉与太阳","poster":"/syzxaCGdVZ9YWUHctN29fVUuGkb.jpg","year":"2026"},{"id":1402181,"name":"案发现场","poster":"/kfc4w3OX8QsFm8f9MPUdmGheNl3.jpg","year":"2026"},{"id":1765072,"name":"一切如你所见","poster":"/rqYy3OvpmJL7ENAld0QCZJmhmPY.jpg","year":"2026"},{"id":1588626,"name":"重返心动圣诞","poster":"/tUlyr4AKewH4TCW9afjeYgJXpZl.jpg","year":"2026"}],"series":[{"id":64840,"name":"信号","poster":"/z0I8jcDQ4A70TMp12pFZJxaGMo8.jpg","year":"2016"},{"id":258862,"name":"神之珠","poster":"/4tFAkQYedSlLFFxwSpnzTM9FJXr.jpg","year":"2026"},{"id":294607,"name":"核潜密令","poster":"/57HDehyGb3HDLah0infmvT8padS.jpg","year":"2026"},{"id":107113,"name":"大楼里只有谋杀","poster":"/wdwcAEAcSYCVZLUuCw6aaP35a4I.jpg","year":"2021"},{"id":250670,"name":"贵族高中：我们之间的鸿沟","poster":"/eBQ3iqNu6b76XrhwN1OQE9AfM02.jpg","year":"2024"},{"id":259909,"name":"嗜血法医：杀魔复生","poster":"/7VEnzLC07bIlOtSxnNKrXd5vMWO.jpg","year":"2025"},{"id":288672,"name":"Pride and Prejudice","poster":"/aiUV408gBo2yuKhLg5YoVs3Z6TU.jpg","year":"2026"},{"id":171802,"name":"Blade Runner 2099","poster":"/q3n6nEjq433I1OE64ZYkAvCqlKO.jpg","year":"2026"},{"id":224377,"name":"哈利·波特","poster":"/dqPKf8Ox9YGaeDIo7M9CKDbpQ1L.jpg","year":"2026"},{"id":84773,"name":"指环王：力量之戒","poster":"/x4puqjv2DJL5JnicLzEl8YmEkNc.jpg","year":"2022"},{"id":130853,"name":"坏猴子","poster":"/hE0F8gAafaNWadntvcnkWFt6SFj.jpg","year":"2024"},{"id":291507,"name":"青春共体","poster":"/nJ88PfR5ah5PAbybxMfeCvxJ5Yy.jpg","year":"2026"},{"id":302987,"name":"天赋","poster":"/mLt9ra3NoSgF1zEwEbsQa7m2eGa.jpg","year":"2026"},{"id":157061,"name":"魔鬼时刻","poster":"/56OqzBFmwLKncUoiIPcwCfxxHf9.jpg","year":"2022"},{"id":231620,"name":"现在就出发","poster":"/dtW4geMnFX2YCx6n3Ao0LkR14Hu.jpg","year":"2023"},{"id":153312,"name":"塔尔萨之王","poster":"/7kIKWlPZraQNQTHrUZWKEZft9hp.jpg","year":"2022"}],"animation":[{"id":791523,"name":"荒野丛林","poster":"/akNZ99hHnUHy7V25GHykEzpeL4d.jpg","year":"2026"},{"id":1538497,"name":"魔法秘境","poster":"/jsAhBolI6Rn9Iva635bNf27rJc2.jpg","year":"2026"},{"id":1595124,"name":"童话继姐妹","poster":"/1cjypoWJTQSjgxL1v8RdSQ4Y6rc.jpg","year":"2026"},{"id":129,"name":"千与千寻","poster":"/dnwMqbndJpOEhoVqjlMU9U7LFle.jpg","year":"2001"},{"id":1084244,"name":"玩具总动员5","poster":"/oo46YfPuMcV9t7KsTiaMVUVRjvJ.jpg","year":"2026"},{"id":1084242,"name":"疯狂动物城2","poster":"/8dUcTbuYgqUd3Yp88zA7x6w3Zrm.jpg","year":"2025"},{"id":940009,"name":"雷·古恩：黑暗星城","poster":"/ytFdjG6v1gytDfwIMPGcaDp5jJQ.jpg","year":"2026"},{"id":911916,"name":"蜘蛛侠：超越宇宙","poster":"/fm7wybxYSybYi7bEs9ldagfBMW1.jpg","year":"2027"},{"id":569094,"name":"蜘蛛侠：纵横宇宙","poster":"/rilpPMoF4LbKcBPb4omiqm7Zjw0.jpg","year":"2023"},{"id":980431,"name":"安昂传奇：最后的气宗","poster":"/uMnhXLchOwDUdlKxCoPO6ijJbEU.jpg","year":"2026"},{"id":324857,"name":"蜘蛛侠：平行宇宙","poster":"/ylS5mFW7M6ReUjKhbEI4N4xB5fA.jpg","year":"2018"},{"id":1204680,"name":"歪心狼对阵ACME","poster":"/xONOMna5Z102bw0jMPBM4H73B9m.jpg","year":"2026"},{"id":1315772,"name":"小黄人与大怪兽","poster":"/y4JWxHZ1dMisqbHhX7ytOAK3wwv.jpg","year":"2026"},{"id":360920,"name":"绿毛怪格林奇","poster":"/b9rYVqq1yfI9rGArsEAGFEO5JtR.jpg","year":"2018"},{"id":1022789,"name":"头脑特工队2","poster":"/gK3jUOpCRlL6uGPhN8PcARt8MZn.jpg","year":"2024"},{"id":1226863,"name":"超级马力欧银河大电影","poster":"/7tLVCMnGg0Q3rWlkoBjdKA0S57R.jpg","year":"2026"}],"chinese":[{"id":154770,"name":"你好，星期六","poster":"/wsTjWy6NE2s3h0neChr0D92ddwI.jpg","year":"2022"},{"id":74561,"name":"明星大侦探","poster":"/bBtd3p4DZmVEuv8L9SelQ0MVE2B.jpg","year":"2016"},{"id":107116,"name":"无上神帝","poster":"/jRVxGrTpUY1dOM1Yf5gt86YjQ46.jpg","year":"2020"},{"id":237020,"name":"百家讲坛：专题集","poster":"/3eHAbgJ8yElDfpWhGxWVNULXF4k.jpg","year":"2001"},{"id":137726,"name":"毛雪汪","poster":"/biarmEDDU3W5WSxCo8rYsykPOpP.jpg","year":"2021"},{"id":121513,"name":"外来媳妇本地郎","poster":"/yubXCrUPIc83Nk53gYARF49rOYV.jpg","year":"2000"},{"id":217772,"name":"猪猪侠","poster":"/9XC8xxZU01ZMtilejudKuJtPHbV.jpg","year":"2006"},{"id":110181,"name":"武神主宰","poster":"/ihVkKv0QBPK8kf8SUajc4cK1Km6.jpg","year":"2020"},{"id":155256,"name":"开心超人联盟","poster":"/9Il7a5oQSpo12wGCkBwkB5S1H3O.jpg","year":"2010"},{"id":49036,"name":"乡村爱情","poster":"/2XlU2bzsESbc6x9lBKe0gyk90oO.jpg","year":"2006"},{"id":104716,"name":"乘风","poster":"/y3ZzkYM26UZ536SzQIhIcswtdGO.jpg","year":"2020"},{"id":76806,"name":"妖神记","poster":"/1YzVxVFGGskTPNm31Je266Mtrne.jpg","year":"2017"},{"id":98031,"name":"奔跑吧","poster":"/jOl12DTFiMcp9ga2KaEKwt5H8oo.jpg","year":"2014"},{"id":126398,"name":"五十公里桃花坞","poster":"/A3C6crK4GQPNt2f43Vq6l2c845Y.jpg","year":"2021"},{"id":124003,"name":"完美世界","poster":"/mNJPCv2dLADVVSgLlzsMJoXdTmb.jpg","year":"2021"},{"id":310751,"name":"哆啦A梦TV版","poster":"/wmydskWjF621H31lF8RVQeRZavf.jpg","year":"1979"}],"asian":[{"id":33238,"name":"Running Man","poster":"/15SMnscZqd7HZ0bzruatOcKUlOV.jpg","year":"2010"},{"id":65733,"name":"哆啦A梦","poster":"/2R1F6QbSefVGTwUgpDTRgFUAZin.jpg","year":"2005"},{"id":60572,"name":"宝可梦","poster":"/gemtXLOh5qM39jrLxYFPt7knrUU.jpg","year":"1997"},{"id":5092,"name":"无限挑战","poster":"/fpXfEfcZu5uDTOKqjwXSGgrL4iY.jpg","year":"2005"},{"id":2661,"name":"假面骑士","poster":"/fIJNVBa6MJStPiOvhLV69nAdu0e.jpg","year":"1971"},{"id":65270,"name":"黄金渔场之明星电台","poster":"/ofo50w2DTFcPkOm3iguWGU3Y8cw.jpg","year":"2007"},{"id":52910,"name":"金炳万的丛林法则","poster":"/qG2JpIDuYhuQOMSLqmMtHBBbfx5.jpg","year":"2011"},{"id":70672,"name":"认识的哥哥","poster":"/srYdgsX2no1UtB2MZr4V4qTC76p.jpg","year":"2015"},{"id":57775,"name":"樱桃小丸子","poster":"/zKFr5sAMBGwu9Scv5e6v5c7oU1I.jpg","year":"1990"},{"id":65282,"name":"我独自生活","poster":"/hbwDXXETI0QUGA14rPYfNVG46KL.jpg","year":"2013"},{"id":35024,"name":"Show!音乐中心","poster":"/nEDZnlxvRN6n09ltAnKj9unckCe.jpg","year":"2005"},{"id":78648,"name":"惊人的星期六","poster":"/y2LiJ7NZeOJyMiomaB6Yl2p9rJK.jpg","year":"2018"},{"id":31910,"name":"火影忍者：疾风传","poster":"/7jGvTx2rvXbXAY6dOmLDMUnBqne.jpg","year":"2007"},{"id":40663,"name":"相棒","poster":"/nhMLqPtIgVMQhyO1O39YQFdiJAW.jpg","year":"2002"},{"id":30984,"name":"死神","poster":"/uZM8PIaimoRxQ3vYqzpZOifGE6Y.jpg","year":"2004"},{"id":39429,"name":"柳熙烈的写生簿","poster":"/gOYCF1iyYiDHqoST7wfkqBCAB8I.jpg","year":"2009"}]}
"""#
}
