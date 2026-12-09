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
        print("iOS media contracts passed")
    }
}
