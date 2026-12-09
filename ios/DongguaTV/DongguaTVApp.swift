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
    private var suggestions: [String] { ["流浪地球", "庆余年", "漫长的季节"] }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                List {
                    Section {
                        VStack(alignment:.leading, spacing:10) {
                            Label("冬瓜 TV", systemImage:"play.rectangle.fill")
                                .font(.title2.bold()).foregroundStyle(.white)
                            Text("今天想看什么？").font(.largeTitle.bold()).foregroundStyle(.white)
                            Button { tab = 1 } label: { Label("搜索电影和剧集", systemImage:"magnifyingglass") }
                                .buttonStyle(.borderedProminent).tint(.white.opacity(0.22)).foregroundStyle(.white)
                        }
                        .frame(maxWidth:.infinity, alignment:.leading).padding(19)
                        .background(LinearGradient(colors:[Color(red:0.04,green:0.28,blue:0.57), Color(red:0.19,green:0.43,blue:0.77)], startPoint:.topLeading,endPoint:.bottomTrailing),
                                    in:RoundedRectangle(cornerRadius:24))
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    if !hot.isEmpty {
                        Section("近期更新") { ForEach(hot) { link($0) } }
                    }
                    Section("试试搜索") {
                        ForEach(suggestions, id: \.self) { name in
                            Button { input = name; activeSearch = name; tab = 1 } label: {
                                Label(name, systemImage:"magnifyingglass")
                            }
                        }
                    }
                }
                .navigationTitle("发现")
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
