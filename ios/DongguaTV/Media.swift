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
