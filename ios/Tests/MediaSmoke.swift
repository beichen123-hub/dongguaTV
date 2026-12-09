import Foundation
@main struct MediaSmoke {
    static func main() throws {
        let json = #"{"site_key":"sample","vod_id":7,"vod_name":"影片","vod_pic":"https://example.org/cover.jpg"}"#
        let title = try JSONDecoder().decode(Title.self,from:Data(json.utf8))
        precondition(title.key == "7" && title.image?.host == "example.org")
        let check = #"{"vod_play_from":"main$$$extra","vod_content":"<p>简介</p>","vod_play_url":"第1集$https://example.org/episode.m3u8?token=a$b#第2集$http://example.org/plain.mp4$$$整片$https://example.org/full.mp4"}"#
        let detail = try JSONDecoder().decode(VideoDetail.self,from:Data(check.utf8))
        precondition(detail.lines.count == 2 && detail.lines[0].episodes.count == 1)
        precondition(detail.lines[0].episodes[0].url.query?.contains("a$b") == true)
        precondition(!detail.summary.contains("<"))
        let url = try MediaAPI().endpoint("search",[URLQueryItem(name:"wd",value:"剧名 & 标点")])
        precondition(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == "剧名 & 标点")
        precondition(MediaAPI.secureURL("https://u:p@example.org/video.mp4") == nil)
        for group in HomeCatalog.Group.allCases {
            let rows = HomeCatalog.entries(group)
            precondition(rows.count >= 12)
            precondition(Set(rows.map(\.id)).count == rows.count)
            precondition(rows.allSatisfy { $0.artworkURL != nil })
        }
        let movieIDs = Set(HomeCatalog.entries(.movies).map(\.id))
        precondition(HomeCatalog.entries(.series).filter { !movieIDs.contains($0.id) }.count >= 12)
        precondition(!HomeCatalog.entries(.animation).contains { $0.name == "流浪地球" })
        print("iOS media and discovery contracts passed")
    }
}
