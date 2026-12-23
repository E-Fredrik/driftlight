import Foundation

/// A small local log of why a song did or did not get a video (`~/Library/Logs/Driftlight-video.log`, cut at 100 KB, never sent anywhere).
func videoLog(_ text: String) {
    let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Driftlight-video.log")
    let line = Data((ISO8601DateFormatter().string(from: Date()) + " " + text + "\n").utf8)
    if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 100_000 { try? FileManager.default.removeItem(at: url) }
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
    else { try? line.write(to: url) }
}

/// Only accept a track-level match, never the first general search result.
enum VideoDiscovery {
    typealias Object = [String: Any]
    static func normalized(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
            .split { !$0.isLetter && !$0.isNumber && !$0.isSymbol }.joined(separator: " ")
    }

    static func query(_ track: VideoSong) -> URL? {
        let artist = normalized(track.artist), title = normalized(track.title)
        guard !artist.isEmpty, !title.isEmpty else { return nil }
        var url = URLComponents(string: "https://archive.org/advancedsearch.php")!
        let q = "mediatype:movies AND title:\"\(title)\" AND (creator:\"\(artist)\" OR title:\"\(artist)\")"
        url.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "rows", value: "12"),
                          URLQueryItem(name: "output", value: "json")] +
            ["identifier", "title", "creator"].map { URLQueryItem(name: "fl[]", value: $0) }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url
    }

    static func candidates(_ data: Object, for track: VideoSong) -> [String] {
        guard let response = data["response"] as? Object, let results = response["docs"] as? [Object] else { return [] }
        let a = normalized(track.artist), t = normalized(track.title)
        let endings = ["", " official music video", " official video", " music video", " mv"]
        return results.compactMap { item -> String? in
            guard let id = item["identifier"] as? String, !id.isEmpty, !id.hasPrefix("."),
                  id.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }),
                  let title = item["title"] as? String else { return nil }
            let creators = item["creator"] as? [String] ?? [item["creator"] as? String ?? ""]
            let byArtist = creators.contains { normalized($0) == a }
            let name = normalized(title)
            return endings.contains { name == a + " " + t + $0 || (byArtist && name == t + $0) } ? id : nil
        }
    }

    static func movie(_ metadata: Object, id: String, duration: Double) -> URL? {
        guard duration > 0, duration.isFinite, let files = metadata["files"] as? [Object],
              metadata["is_dark"] as? Bool != true else { return nil }
        var options: [(name: String, difference: Double, oversized: Bool)] = []
        for file in files {
            guard let name = file["name"] as? String, name.lowercased().hasSuffix(".mp4"),
                  !name.contains("/"), !name.contains("\\"), !name.hasPrefix("."),
                  file["private"] == nil, file["format"] as? String != "Sample",
                  let length = (file["length"] as? NSNumber)?.doubleValue ?? Double(file["length"] as? String ?? ""),
                  abs(length-duration) <= min(8, max(2, duration*0.025)) else { continue }
            let bytes = (file["size"] as? NSNumber)?.intValue ?? Int(file["size"] as? String ?? "") ?? 0
            options.append((name, abs(length-duration), bytes > TemporaryMovie.limit))
        }
        guard let best = options.min(by: { $0.oversized == $1.oversized ? $0.difference < $1.difference : !$0.oversized }) else { return nil }
        return URL(string: "https://archive.org/download/")!.appendingPathComponent(id).appendingPathComponent(best.0)
    }

    static func fetch(_ url: URL, googleKey: String? = nil) async throws -> Object {
        var request = URLRequest(url: url, timeoutInterval: 10)
        if let googleKey {
            guard url.host == "youtube.googleapis.com" else { throw URLError(.badURL) }
            request.setValue(googleKey, forHTTPHeaderField: "X-Goog-Api-Key")
        }
        request.setValue("Driftlight/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 5_000_000,
              let object = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw URLError(.badServerResponse)
        }
        return object
    }

    static func archive(_ song: VideoSong, duration: Double) async throws -> URL? {
        guard duration > 0, let request = query(song) else { return nil }
        let results = try await fetch(request)
        for id in candidates(results, for: song).prefix(3) {
            try Task.checkCancellation()
            let metadata = try await fetch(URL(string: "https://archive.org/metadata/")!.appendingPathComponent(id))
            if let match = movie(metadata, id: id, duration: duration) { return match }
        }
        return nil
    }
}

extension VideoDiscovery {
    static func videoQuery(_ song: VideoSong, direct: Bool) -> URL? {
        guard !normalized(song.artist).isEmpty, !normalized(song.title).isEmpty else { return nil }
        var parts = URLComponents(string: direct ? "https://youtube.googleapis.com/youtube/v3/search"
            : "https://www.theaudiodb.com/api/v1/json/123/searchtrack.php")!
        let fields = direct
            ? ["part": "snippet", "type": "video", "videoEmbeddable": "true", "videoSyndicated": "true",
               "maxResults": "8", "q": song.artist + " " + song.title + " official music video"]
            : ["s": song.artist, "t": song.title]
        parts.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    static func catalogVideo(_ data: Object, song: VideoSong, duration: Double) -> URL? {
        for row in data["track"] as? [Object] ?? [] {
            guard let artist = row["strArtist"] as? String, normalized(artist) == normalized(song.artist),
                  let title = row["strTrack"] as? String, normalized(title) == normalized(song.title),
                  let link = row["strMusicVid"] as? String, let url = YouTubeClip.parse(link),
                  YouTubeClip.id(url) != nil else { continue }
            let millis = (row["intDuration"] as? NSNumber)?.doubleValue ?? Double(row["intDuration"] as? String ?? "")
            if let millis, millis > 0, duration > 0, abs(millis / 1000 - duration) > 8 { continue }
            return url
        }
        return nil
    }

    static func youtubeVideo(_ data: Object, song: VideoSong) -> URL? {
        let artist = normalized(song.artist), title = normalized(song.title)
        let suffixes = [" official music video", " official video", " music video", " mv", " official mv", " m v"]
        for item in data["items"] as? [Object] ?? [] {
            guard let id = (item["id"] as? Object)?["videoId"] as? String,
                  let url = YouTubeClip.parse("https://www.youtube.com/watch?v=" + id), YouTubeClip.id(url) == id,
                  let snippet = item["snippet"] as? Object, let name = snippet["title"] as? String,
                  let channel = snippet["channelTitle"] as? String else { continue }
            let byArtist = [artist, artist + "vevo", artist + " official"].contains(normalized(channel))
            let label = normalized(name.replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\""))
            if suffixes.contains(where: { label == artist + " " + title + $0 || (byArtist && label == title + $0) }) {
                return url
            }
        }
        return nil
    }

    /// YouTube first (through yt-dlp, the user's own install): its results say which channel is verified and how often a video was watched, so the
    /// official video can be told from a lyric video. The catalogues know less and only fill in.
    static func search(_ song: VideoSong, duration: Double, key: String?) async throws -> URL? {
        for _ in 0..<2 {  // twice: a flaky connection often answers the second time
            if let found = await youtubeSearch(song, duration: duration) { return found }
            try Task.checkCancellation()
        }
        return try await catalogSearch(song, duration: duration, key: key)
    }

    /// Whole words that say a video is something other than the official one.
    private static let unwanted = ["lyrics", "lyric", "lirik", "letra", "letras", "paroles", "color coded", "live", "tour", "concert", "cover", "reaction", "instrumental", "karaoke", "remix", "audio",
                                   "acoustic", "visualizer", "visualiser", "sped up", "slowed", "nightcore", "fan", "fanmade", "unofficial", "not a mv", "teaser", "trailer", "sampler", "commercial", "premiere",
                                   "shorts", "fancam", "behind", "making", "tutorial", "dance practice", "first take", "studio choom", "mcountdown", "m countdown", "music core",
                                   "inkigayo", "music bank", "show champion", "가사", "歌詞", "歌词"]
    /// Mostly a stage or a dance room, but some official videos carry them: "Official MV (Performance ver.1)".
    private static let doubtful = ["dance", "performance", "choreography"]
    private static let surely = ["official video", "official music video", "official mv", "official m v"]
    private static let official = ["official video", "official music video", "music video", "official mv", "mv", "m v", "뮤직비디오", "ミュージックビデオ"]

    private static func says(_ text: String, _ word: String) -> Bool {
        word.allSatisfy(\.isASCII) ? (" " + text + " ").contains(" " + word + " ") : text.contains(word)  // Korean, Japanese and Chinese run words together
    }
    /// The title without what players add to it: "(feat. X)", "- Remastered 2011".
    static func core(_ title: String) -> String {
        title.replacing(#/(?i)\s*[(\[](feat|ft|with)\b[^)\]]*[)\]]/#, with: "").replacing(#/(?i)\s+-\s+[^-]*\b(remaster(ed)?|version|edit|mix)\b.*$/#, with: "")
    }

    /// Players and YouTube can write one title in two scripts: "Super" is "손오공" there. Only believed when another result names both.
    private static func alsoCalled(_ name: String, title: String, artist: String, rows: [String]) -> Bool {
        let known = Set((artist + " official music video mv m v").split(separator: " ")), other = name.split(separator: " ").filter { !known.contains($0) }
        guard name.contains(artist), !other.isEmpty, other.allSatisfy({ !$0.contains(where: \.isASCII) }) else { return false }
        return rows.contains { row in row != name && says(row, title) && row.contains(artist) && other.allSatisfy { row.contains($0) } }
    }

    /// The official video among YouTube's results, or nil. A row is: id, length, title, channel, verified, views.
    /// The length says little: official videos often have an intro or a story, while lyric videos have exactly the song's length.
    static func rank(_ output: String, song: VideoSong, duration: Double) -> URL? {
        let a = normalized(song.artist), t = normalized(core(song.title)), wanted = normalized(song.title + " " + song.artist)
        guard !a.isEmpty, !t.isEmpty else { return nil }
        let lines = output.split(separator: "\n"), rows = lines.compactMap { $0.split(separator: "\t", omittingEmptySubsequences: false).dropFirst(2).first.map { normalized(String($0)) } }
        var best: (score: Double, id: String)?
        for (position, line) in lines.enumerated() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 4, f[0].range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil else { continue }
            let name = normalized(f[2]), channel = normalized(f[3]), length = Double(f[1])
            guard name.contains(t) || alsoCalled(name, title: t, artist: a, rows: rows), name.contains(a) || channel.contains(a) else { continue }
            if unwanted.contains(where: { (says(name, $0) || says(channel, $0)) && !says(wanted, $0) }) { continue }
            let labelled = official.contains { says(name, $0) }, sure = surely.contains { says(name, $0) }
            let doubt = doubtful.contains { says(name, $0) && !says(wanted, $0) }
            if doubt && !sure { continue }
            let gap = duration > 0 ? length.map { $0 - duration } ?? 0 : 0
            guard gap > -max(12, duration * 0.12), gap < (sure ? 240 : 110) else { continue }  // some official videos are short films

            let own = channel.contains(a) || channel.contains("vevo")
            let verified = f.count > 4 && f[4] == "True", views = f.count > 5 ? Double(f[5]) ?? 0 : 0
            guard own || (verified && labelled) else { continue }  // a record company's channel is verified, a re-upload's is not
            // A bare title of exactly the song's length is mostly the audio with a still picture, unless very many watched it
            if !labelled, abs(gap) <= 2, views < 1_000_000 { continue }

            let score = (labelled ? 6 : 0) + (own ? 3 : 0) + (verified ? 3 : 0) + log10(max(1, views)) - abs(gap) / 30 - Double(position) * 0.2 - (doubt ? 2 : 0)
            if best == nil || score > best!.score { best = (score, f[0]) }
        }
        return best.flatMap { URL(string: "https://www.youtube.com/watch?v=" + $0.id) }
    }

    static func youtubeSearch(_ song: VideoSong, duration: Double) async -> URL? {
        guard let tool = TemporaryMovie.ytdlp, !normalized(song.artist).isEmpty, !normalized(song.title).isEmpty else { return nil }
        let query = "ytsearch10:" + song.artist + " " + core(song.title) + " official music video"
        let output: String = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = tool
                p.arguments = ["--flat-playlist", "--no-warnings", "--socket-timeout", "10", "--print", "%(id)s\t%(duration)s\t%(title)s\t%(channel)s\t%(channel_is_verified)s\t%(view_count)s", query]
                let pipe = Pipe()
                p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: ""); return }
                DispatchQueue.global().asyncAfter(deadline: .now() + 25) { if p.isRunning { p.terminate() } }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: String(decoding: data.prefix(200_000), as: UTF8.self))
            }
        }
        let picked = rank(output, song: song, duration: duration)
        videoLog("youtube search \(song.artist) / \(song.title) length \(Int(duration)): \(output.split(separator: "\n").count) results -> \(picked?.absoluteString ?? "no match")")
        return picked
    }

    private static func catalogSearch(_ song: VideoSong, duration: Double, key: String?) async throws -> URL? {
        guard let catalog = videoQuery(song, direct: false) else { return nil }
        return try await withThrowingTaskGroup(of: URL?.self) { group in
            group.addTask { try await archive(song, duration: duration) }
            group.addTask {
                if let key, let query = videoQuery(song, direct: true),
                   let data = try? await fetch(query, googleKey: key),
                   let match = youtubeVideo(data, song: song) { return match }
                try Task.checkCancellation()
                return catalogVideo(try await fetch(catalog), song: song, duration: duration)
            }
            var fallback: URL?
            var failures = 0
            while let result = await group.nextResult() {
                try Task.checkCancellation()
                switch result {
                case .success(let url?):
                    if YouTubeClip.id(url) != nil { fallback = url; continue }
                    group.cancelAll()
                    return url
                case .failure: failures += 1
                default: break
                }
            }
            if failures == 2 { throw URLError(.cannotConnectToHost) }
            return fallback
        }
    }
}
