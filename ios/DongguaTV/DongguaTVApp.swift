import SwiftUI
import AVKit
import Combine

@main
struct DongguaTVApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

struct Watch: Codable, Identifiable {
    let title: Title
    let episode: String
    let position: Double
    var id: String { title.id }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var favorites: [Title]
    @Published private(set) var recent: [Watch]
    private let defaults = UserDefaults.standard
    init() {
        let defaults = UserDefaults.standard
        favorites = defaults.data(forKey:"favorites.v1").flatMap { try? JSONDecoder().decode([Title].self, from:$0) } ?? []
        recent = defaults.data(forKey:"watch.v1").flatMap { try? JSONDecoder().decode([Watch].self, from:$0) } ?? []
    }
    func toggle(_ title: Title) {
        if let i = favorites.firstIndex(where: { $0.id == title.id }) { favorites.remove(at:i) }
        else { favorites.insert(title, at:0) }
        defaults.set(try? JSONEncoder().encode(favorites), forKey:"favorites.v1")
    }
    func save(_ title: Title, _ episode: Episode, _ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        recent.removeAll { $0.id == title.id }
        recent.insert(Watch(title:title, episode:episode.id, position:seconds), at:0)
        recent = Array(recent.prefix(100))
        defaults.set(try? JSONEncoder().encode(recent), forKey:"watch.v1")
    }
}

@MainActor
struct RootView: View {
    @StateObject private var library = LibraryStore()
    @State private var tab = 0
    @State private var input = ""
    @State private var activeSearch = ""
    @State private var titles: [Title] = []
    @State private var hot: [Title] = []
    @State private var loading = false
    @State private var error: String?
    private let api = MediaAPI()
    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                DiscoveryHome(hot: hot, recent: library.recent, openSearch: { term in
                    input = term
                    if !term.isEmpty { activeSearch = term }
                    tab = 1
                }, openLibrary: { tab = 2 })
                .navigationDestination(for: DiscoveryRoute.self) { route in
                    switch route {
                    case let .title(title, episode): DetailView(title: title, library: library, resumeEpisode: episode)
                    case let .lookup(name): SourceLookupView(name: name, library: library)
                    }
                }
                .task { if let values = try? await api.hot() { hot = values } }
                .refreshable { if let values = try? await api.hot() { hot = values } }
            }.tabItem { Label("发现",systemImage:"sparkles.tv") }.tag(0)

            NavigationStack {
                List {
                    if loading {
                        HStack(spacing:12) { ProgressView(); Text("正在搜索播放源…").foregroundStyle(.secondary) }
                    } else if let error {
                        ContentUnavailableView("搜索暂不可用",systemImage:"wifi.exclamationmark",description:Text(error))
                    } else if !activeSearch.isEmpty && titles.isEmpty {
                        ContentUnavailableView("没有找到相关影片",systemImage:"magnifyingglass",description:Text("试试完整片名或更短的关键词。"))
                    } else if activeSearch.isEmpty {
                        ContentUnavailableView("搜索电影和剧集",systemImage:"magnifyingglass")
                    }
                    ForEach(titles) { link($0) }
                }
                .navigationTitle("搜索")
                .searchable(text:$input, placement:.navigationBarDrawer(displayMode:.always),prompt:"片名")
                .onSubmit(of:.search) { activeSearch = input.trimmingCharacters(in:.whitespacesAndNewlines) }
                .onChange(of:input) { _, new in if new.isEmpty { activeSearch = "" } }
                .task(id:activeSearch) {
                    let query = activeSearch
                    titles = []; error = nil; loading = !query.isEmpty
                    guard !query.isEmpty else { return }
                    defer { if !Task.isCancelled && query == activeSearch { loading = false } }
                    do {
                        let result = try await api.search(query)
                        guard !Task.isCancelled, query == activeSearch else { return }
                        titles = result
                    } catch {
                        guard !Task.isCancelled, query == activeSearch else { return }
                        self.error = error.localizedDescription
                    }
                }
            }.tabItem { Label("搜索",systemImage:"magnifyingglass") }.tag(1)

            NavigationStack {
                List {
                    Section("最近观看") {
                        if library.recent.isEmpty { Text("还没有观看记录").foregroundStyle(.secondary) }
                        ForEach(library.recent) { record in link(record.title) }
                    }
                    Section("我的收藏") {
                        if library.favorites.isEmpty { Text("收藏的影片会显示在这里").foregroundStyle(.secondary) }
                        ForEach(library.favorites) { title in
                            link(title).swipeActions { Button("移除",role:.destructive){ library.toggle(title) } }
                        }
                    }
                    Text("此预览版的片库保存在本机。").font(.footnote).foregroundStyle(.secondary)
                }
                .navigationTitle("片库")
            }.tabItem { Label("片库",systemImage:"books.vertical") }.tag(2)
        }.tint(.blue)
    }

    private func link(_ title: Title) -> some View {
        NavigationLink { DetailView(title:title,library:library) } label: { TitleRow(title:title) }
    }
}

struct Cover: View {
    let url: URL?
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        AsyncImage(url:url) { phase in
            if let image = phase.image { image.resizable().scaledToFill() }
            else { Rectangle().fill(Color.blue.opacity(0.1)).overlay { Image(systemName:"film").foregroundStyle(.secondary) } }
        }
        .frame(width:width,height:height).clipped().clipShape(.rect(cornerRadius:10))
        .accessibilityHidden(true)
    }
}

struct TitleRow: View {
    let title: Title
    var body: some View {
        HStack(spacing:12) {
            Cover(url:title.image, width:46, height:63)
            VStack(alignment:.leading,spacing:5) {
                Text(title.name).font(.headline).lineLimit(2)
                Text([title.provider.isEmpty ? title.source : title.provider,title.note].filter{ !$0.isEmpty }.joined(separator:" · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

@MainActor
struct DetailView: View {
    let title: Title
    @ObservedObject var library: LibraryStore
    var resumeEpisode: String? = nil
    @State private var resumedOnArrival = false
    @State private var detail: VideoDetail?
    @State private var loading = false
    @State private var error: String?
    @State private var retry = 0
    @State private var activeEpisode: Episode?
    var body: some View {
        List {
            Section {
                HStack(alignment:.center,spacing:16) {
                    Cover(url:MediaAPI.secureURL(detail?.cover ?? "") ?? title.image, width:88, height:122)
                    VStack(alignment:.leading,spacing:8) {
                        Text(title.name).font(.title2.bold())
                        Text(title.provider.isEmpty ? title.source : title.provider).foregroundStyle(.secondary)
                    }
                }.padding(.vertical,6)
            }
            if loading { HStack { ProgressView(); Text("正在加载播放源…") } }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("重新加载") { retry += 1 }
                }
            }
            if let detail {
                if !detail.summary.isEmpty {
                    Section("剧情简介") { Text(detail.summary).font(.subheadline).textSelection(.enabled) }
                }
                let lines = detail.lines
                if lines.isEmpty { Section("播放源") { Text(MediaError.unavailable.localizedDescription).foregroundStyle(.secondary) } }
                ForEach(lines) { line in
                    Section(line.name) {
                        ForEach(line.episodes) { part in
                            Button { activeEpisode = part } label: {
                                Label(part.name, systemImage:"play.circle")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("影片详情").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                let isSaved = library.favorites.contains(where: { $0.id == title.id })
                Button { library.toggle(title) } label: {
                    Image(systemName:isSaved ? "heart.fill" : "heart").accessibilityLabel(isSaved ? "取消收藏" : "收藏")
                }
            }
        }
        .task(id:retry) {
            error = nil; loading = true
            defer { if !Task.isCancelled { loading = false } }
            do {
                let item = try await MediaAPI().detail(title)
                guard !Task.isCancelled else { return }
                detail = item
                if !resumedOnArrival, let resumeEpisode,
                   let match = item.lines.flatMap(\.episodes).first(where: { $0.id == resumeEpisode }) {
                    resumedOnArrival = true
                    activeEpisode = match
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .fullScreenCover(item:$activeEpisode) { episode in
            PlayerScreen(title:title, episode:episode, library:library)
        }
    }
}

@MainActor
struct PlayerScreen: View {
    let title: Title
    let episode: Episode
    @ObservedObject var library: LibraryStore
    @State private var player: AVPlayer?
    @State private var playError = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player { VideoPlayer(player:player) }
                if playError {
                    VStack(spacing:12) {
                        Text("这条线路暂时无法播放")
                        Button("重试") { openPlayer() }.buttonStyle(.borderedProminent)
                    }.foregroundStyle(.white).padding(18).background(.black,in:.rect(cornerRadius:18))
                }
            }
            .navigationTitle(episode.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.topBarLeading) { Button("完成") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear { if player == nil { openPlayer() } }
        .onReceive(NotificationCenter.default.publisher(for:AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
            guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            playError = true
        }
        .onDisappear {
            guard let player else { return }
            let seconds = player.currentTime().seconds
            if seconds.isFinite && (seconds > 0 || !playError) { library.save(title,episode,seconds) }
            player.pause()
        }
    }

    private func openPlayer() {
        let next = AVPlayer(url:episode.url)
        player?.pause()
        player = next
        playError = false
        if let saved = library.recent.first(where: { $0.id == title.id && $0.episode == episode.id }), saved.position > 2 {
            next.seek(to:CMTime(seconds:saved.position, preferredTimescale:600)) { finished in
                if finished { next.play() }
            }
        } else { next.play() }
    }
}

enum DiscoveryRoute: Hashable {
    case title(Title, String?)
    case lookup(String)
}

@MainActor
struct SourceLookupView: View {
    let name: String
    @ObservedObject var library: LibraryStore
    @State private var results: [Title] = []
    @State private var loading = true
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("正在搜索播放源…") }
            } else if let error {
                Section { Text(error); Button("重试") { retry += 1 } }
            } else if results.isEmpty {
                ContentUnavailableView("暂未找到播放源", systemImage: "film")
            } else {
                let exact = results.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == name }
                Section(exact.isEmpty ? "相关片名，请确认" : "同名片源") {
                    ForEach(exact.isEmpty ? results : exact) { title in
                        NavigationLink { DetailView(title: title, library: library) } label: { TitleRow(title: title) }
                    }
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: retry) {
            loading = true; error = nil; results = []
            defer { if !Task.isCancelled { loading = false } }
            do {
                let found = try await MediaAPI().search(name)
                if !Task.isCancelled { results = found }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

@MainActor
struct DiscoveryHome: View {
    enum Genre: String, CaseIterable, Identifiable {
        case all = "推荐", movies = "电影", series = "剧集", animation = "动画"
        var id: String { rawValue }
        var subtitle: String {
            switch self {
            case .all: return "今天看点什么"
            case .movies: return "从科幻到悬疑"
            case .series: return "找一部好剧慢慢看"
            case .animation: return "不只给小朋友"
            }
        }
    }

    let hot: [Title]
    let recent: [Watch]
    let openSearch: (String) -> Void
    let openLibrary: () -> Void
    @State private var genre: Genre = .all

    private var featured: HomePick { HomePick.picks[0] }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.top, 8).padding(.bottom, 10)
            categories.padding(.bottom, 10)
            ScrollView {
                if genre == .all {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        tile(featured) { hero(featured) }
                        if !recent.isEmpty { watchRail }
                        if !hot.isEmpty {
                            rail("近期更新", subtitle: "来自当前片源", items: Array(hot.prefix(16)).enumerated().map {
                                HomePick(name: $0.element.name, genre: .all, style: $0.offset, title: $0.element)
                            }, viewAll: nil)
                        }
                        ForEach([Genre.movies, .series, .animation]) { category in
                            rail(category.rawValue, subtitle: category.subtitle, items: HomePick.items(category), viewAll: category)
                        }
                        rail("华语剧", subtitle: "与 Android 首页同源", items: HomePick.region(.chinese), viewAll: .series)
                        rail("日韩剧", subtitle: "与 Android 首页同源", items: HomePick.region(.asian), viewAll: .series)
                        attribution
                    }
                    .padding(.top, 6).padding(.bottom, 20)
                } else {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        grid(genre.rawValue, items: HomePick.items(genre))
                        if genre == .series {
                            grid("华语剧", items: HomePick.region(.chinese))
                            grid("日韩剧", items: HomePick.region(.asian))
                        }
                        attribution
                    }
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 20)
                }
            }
            .id(genre)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var attribution: some View {
        Text("片单及海报数据来自 TMDB · 具体可播内容以片源搜索为准")
            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
    }

    private func grid(_ heading: String, items: [HomePick]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(items.count) 部").font(.footnote).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105, maximum: 175), spacing: 12, alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(items) { pick in
                    tile(pick) { poster(pick, fixedWidth: nil) }
                }
            }
        }
    }

    private func poster(_ pick: HomePick, fixedWidth: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Artwork(pick: pick, wide: false)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 15))
                .accessibilityHidden(true)
            Text(pick.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: fixedWidth)
        .contentShape(.interaction, Rectangle())
        .accessibilityLabel(pick.name)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("冬瓜 TV")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("发现你的下一部好片").foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            Spacer(minLength: 4)
            Button { openSearch("") } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .circle)
            }
            .accessibilityLabel("搜索电影和剧集")
        }
        .padding(.horizontal, 20)
    }

    private var categories: some View {
        Picker("影片分类", selection: $genre) {
            ForEach(Genre.allCases) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
        .accessibilityIdentifier("discover.category")
    }

    private func hero(_ pick: HomePick) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(pick: pick, wide: true)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.24), .black.opacity(0.88)], startPoint: .top, endPoint: .bottom) }
            VStack(alignment: .leading, spacing: 7) {
                Text("首页精选").font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.55), in: .capsule)
                Text(pick.name).font(.system(size: 32, weight: .bold))
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Text("查看详情和播放源").font(.subheadline)
                Label("查看影片", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .foregroundStyle(.black)
                    .background(.white, in: .capsule)
                    .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: 286)
        .clipShape(.rect(cornerRadius: 25))
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private func watchRailHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var watchRail: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                watchRailHeading("继续观看", subtitle: "从上次停下的地方接着看")
                Spacer()
                Button("片库", action: openLibrary).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(recent.prefix(6))) { record in
                        NavigationLink(value: DiscoveryRoute.title(record.title, record.episode)) {
                            HStack(spacing: 10) {
                                Cover(url: record.title.image, width: 49, height: 63)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.title.name).font(.subheadline.bold()).lineLimit(2)
                                    Text("接着看").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.circle.fill").foregroundStyle(Color.blue)
                            }
                            .frame(width: 190, alignment: .leading)
                            .padding(9)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }.padding(.horizontal, 20).scrollTargetLayout()
            }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        }
    }

    private func rail(_ title: String, subtitle: String, items: [HomePick], viewAll: Genre?) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                watchRailHeading(title, subtitle: subtitle)
                Spacer()
                if let viewAll {
                    Button("查看全部") { genre = viewAll }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityLabel("查看全部" + title)
                }
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 13) {
                    ForEach(items) { pick in
                        tile(pick) { poster(pick, fixedWidth: 116) }
                    }
                }.padding(.horizontal, 20)
            }.scrollIndicators(.hidden)
        }
    }

    private func tile<LabelBody: View>(_ pick: HomePick, @ViewBuilder label: () -> LabelBody) -> some View {
        NavigationLink(value: pick.title.map { DiscoveryRoute.title($0, nil) } ?? .lookup(pick.name)) {
            label().contentShape(.interaction, Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Artwork: View {
    let pick: HomePick
    let wide: Bool

    var body: some View {
        Color.clear.overlay {
            GeometryReader { geo in
                ZStack {
                    LinearGradient(colors: pick.palette, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1.5)
                        .frame(width: wide ? 190 : 94)
                        .offset(x: wide ? geo.size.width * 0.27 : 22, y: wide ? -63 : -20)
                    Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1.5)
                        .frame(width: wide ? 132 : 66)
                        .offset(x: wide ? geo.size.width * 0.27 : 22, y: wide ? -63 : -20)
                    Image(systemName: pick.icon)
                        .font(.system(size: wide ? 85 : 42, weight: .light))
                        .foregroundStyle(.white.opacity(0.8))
                        .offset(x: wide ? geo.size.width * 0.27 : 12, y: wide ? -63 : -5)
                    if let url = pick.title?.image ?? pick.posterURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }.accessibilityHidden(true)
    }
}

struct HomePick: Identifiable {
    let name: String
    let genre: DiscoveryHome.Genre
    let style: Int
    let title: Title?
    var posterURL: URL? = nil
    var metadataID: String? = nil
    var id: String { title?.id ?? metadataID ?? name }
    var icon: String {
        switch genre {
        case .movies: return style.isMultiple(of: 2) ? "sparkles" : "film"
        case .series: return "tv"
        case .animation: return "wand.and.stars"
        case .all: return "play.rectangle"
        }
    }
    var palette: [Color] {
        let palette: [[UInt32]] = [
            [0x091C48, 0x317CEA], [0x201941, 0x694AA5], [0x0C3342, 0x217E86],
            [0x421B33, 0xA54B65], [0x452918, 0xB55736], [0x173A30, 0x418476]
        ]
        return palette[style % palette.count].map { value in
            Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
        }
    }
    static func items(_ genre: DiscoveryHome.Genre) -> [HomePick] {
        let bundled = picks.filter { $0.genre == genre }
        let group: HomeCatalog.Group
        switch genre {
        case .movies: group = .movies
        case .series: group = .series
        case .animation: group = .animation
        case .all: return bundled
        }
        let names = Set(bundled.map(\.name))
        return bundled + metadata(group, genre: genre).filter { !names.contains($0.name) }
    }

    static func region(_ group: HomeCatalog.Group) -> [HomePick] {
        metadata(group, genre: .series)
    }

    private static func metadata(_ group: HomeCatalog.Group, genre: DiscoveryHome.Genre) -> [HomePick] {
        HomeCatalog.entries(group).enumerated().map { index, item in
            HomePick(name: item.name, genre: genre, style: index, title: nil, posterURL: item.artworkURL,
                     metadataID: group.rawValue + ":" + String(item.id))
        }
    }

    // Editorial picks are available offline. Missing or changed sources go through search, not guessed streams.
    static let picks: [HomePick] = [
        HomePick(name: "流浪地球", genre: .movies, style: 0, title: Title(source: "guangsu", key: "41107", name: "流浪地球", cover: "https://img.guangsuimage.com/upload/vod/20220411-1/494cd9c72e5c6098760c2d2f862c14e1.jpg", provider: "光速资源", note: "正片")),
        HomePick(name: "盗梦空间", genre: .movies, style: 1, title: Title(source: "db", key: "27965", name: "盗梦空间", cover: "https://img.bdzyimg1.com/upload/vod/20250525-1/ffcddc26b3a6414226a625939f11dcd2.jpg", provider: "百度云资源", note: "更新HD")),
        HomePick(name: "让子弹飞", genre: .movies, style: 2, title: Title(source: "hongniu", key: "56401", name: "让子弹飞", cover: "https://hongniuzyimage.com/cover/771f0d31d334435279ea1ea02b2c660c.jpg", provider: "红牛资源", note: "正片")),
        HomePick(name: "星际穿越", genre: .movies, style: 3, title: nil),
        HomePick(name: "开端", genre: .series, style: 4, title: Title(source: "guangsu", key: "162241", name: "开端", cover: "https://img.guangsuimage.com/cover/ca06b6444bbee0166ab2850a0400b8ba.jpg", provider: "光速资源", note: "正片")),
        HomePick(name: "漫长的季节", genre: .series, style: 5, title: Title(source: "guangsu", key: "97577", name: "漫长的季节", cover: "https://img.guangsuimage.com/cover/99ee2d61ce22795acc55825466a1150f.jpg", provider: "光速资源", note: "第12集")),
        HomePick(name: "琅琊榜", genre: .series, style: 6, title: Title(source: "guangsu", key: "58669", name: "琅琊榜", cover: "https://img.guangsuimage.com/upload/vod/20220513-1/5385b6f5b09a82a43627da36a12ba89a.jpg", provider: "光速资源", note: "第54集")),
        HomePick(name: "三体", genre: .series, style: 7, title: Title(source: "hongniu", key: "143777", name: "三体", cover: "https://hongniuzyimage.com/cover/a19be16e356ec7af4662e553cc740906.jpg", provider: "红牛资源", note: "第15集")),
        HomePick(name: "寻梦环游记", genre: .animation, style: 8, title: Title(source: "guangsu", key: "41365", name: "寻梦环游记", cover: "https://img.guangsuimage.com/upload/vod/20220411-1/cf12ca602c54999d634aa3d21b5671c8.jpg", provider: "光速资源", note: "正片")),
        HomePick(name: "头脑特工队", genre: .animation, style: 9, title: Title(source: "guangsu", key: "56903", name: "头脑特工队", cover: "https://img.guangsuimage.com/upload/vod/20220505-1/ea329b8ffe96fe072b075bd2aa02d61b.jpg", provider: "光速资源", note: "正片")),
        HomePick(name: "疯狂动物城", genre: .animation, style: 10, title: Title(source: "guangsu", key: "77860", name: "疯狂动物城", cover: "https://img.guangsuimage.com/cover/ee6921d6aa58f31a4ec21e813fed92fd.jpg", provider: "光速资源", note: "正片")),
    ]
}
