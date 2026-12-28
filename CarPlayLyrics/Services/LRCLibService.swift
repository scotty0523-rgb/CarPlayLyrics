import Foundation

public struct LyricsResult: Codable, Sendable {
    public let syncedLines: [LyricLine]
    public let plainLyrics: String?
    public let isInstrumental: Bool
    public let source: String
}

/// A selectable lyric candidate returned by LRCLIB search for manual version switching.
public struct LyricsCandidate: Identifiable, Sendable {
    public let id: Int
    public let trackName: String
    public let artistName: String
    public let albumName: String
    public let duration: Double
    public let hasSyncedLyrics: Bool
    public let isInstrumental: Bool
    public let syncedLyricsRaw: String?
    public let plainLyrics: String?
}

/// Fetches time-synced LRC lyrics from the open LRCLIB API (no API key required).
///
/// Features:
/// - Memory + persistent disk cache (works offline in tunnels / underground parking).
/// - Multi-stage lookup: exact `/api/get` → cleaned `/api/search` → Simplified Chinese fallback → keyword `q` search.
/// - Manual candidate search & version override saved to disk cache.
/// - Traditional Chinese conversion (`Hans-Hant`) for Taiwan/HK users.
public actor LRCLibService {
    public static let shared = LRCLibService()

    private struct LRCLibResponse: Decodable {
        let id: Int?
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private var memoryCache: [String: LyricsResult] = [:]
    private let session: URLSession
    private let userAgent = "CarPlayLyrics/1.2 (iOS; https://lrclib.net)"
    private let cacheDirectory: URL?

    public init(session: URLSession = .shared) {
        self.session = session
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let dir = caches.appendingPathComponent("LyricsCache", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.cacheDirectory = dir
        } else {
            self.cacheDirectory = nil
        }
    }

    public func fetchLyrics(for track: TrackInfo, forceRefresh: Bool = false) async throws -> LyricsResult? {
        if !forceRefresh {
            if let cached = memoryCache[track.cacheKey] {
                return cached
            }
            if let diskCached = loadFromDisk(key: track.cacheKey) {
                let offlineTagged = LyricsResult(
                    syncedLines: diskCached.syncedLines,
                    plainLyrics: diskCached.plainLyrics,
                    isInstrumental: diskCached.isInstrumental,
                    source: "離線快取"
                )
                memoryCache[track.cacheKey] = offlineTagged
                return offlineTagged
            }
        }

        // 1. Exact match (/api/get)
        if let exact = try await fetchExact(track: track) {
            saveToCache(exact, key: track.cacheKey)
            return exact
        }

        // 2. Cleaned title + primary artist search (/api/search)
        let cleanedTitle = cleanTitle(track.title)
        let primaryArtist = extractPrimaryArtist(track.artist)
        if let searched = try await fetchViaSearch(title: cleanedTitle, artist: primaryArtist, targetDuration: track.duration) {
            saveToCache(searched, key: track.cacheKey)
            return searched
        }

        // 3. Traditional -> Simplified Chinese fallback (very common for C-pop in LRCLIB)
        let simplifiedTitle = toSimplifiedChinese(cleanedTitle)
        let simplifiedArtist = toSimplifiedChinese(primaryArtist)
        if simplifiedTitle != cleanedTitle || simplifiedArtist != primaryArtist {
            if let searchedSC = try await fetchViaSearch(title: simplifiedTitle, artist: simplifiedArtist, targetDuration: track.duration) {
                saveToCache(searchedSC, key: track.cacheKey)
                return searchedSC
            }
        }

        // 4. Broad keyword query fallback (?q=...)
        let query = "\(simplifiedTitle) \(simplifiedArtist)".trimmingCharacters(in: .whitespaces)
        if !query.isEmpty,
           let broad = try await fetchViaKeyword(query: query, targetDuration: track.duration) {
            saveToCache(broad, key: track.cacheKey)
            return broad
        }

        return nil
    }

    /// Searches LRCLIB for candidate versions so the user can manually switch if auto-match picked the wrong version.
    public func searchCandidates(query: String) async throws -> [LyricsCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else { return [] }

        let (data, status) = try await performGET(url: url)
        guard status == 200 else { return [] }

        let results = try JSONDecoder().decode([LRCLibResponse].self, from: data)
        var candidates: [LyricsCandidate] = results.compactMap { dto in
            guard let id = dto.id else { return nil }
            let synced = dto.syncedLyrics
            let hasSynced = !(synced ?? "").isEmpty
            return LyricsCandidate(
                id: id,
                trackName: dto.trackName ?? "未知曲目",
                artistName: dto.artistName ?? "未知歌手",
                albumName: dto.albumName ?? "",
                duration: dto.duration ?? 0,
                hasSyncedLyrics: hasSynced,
                isInstrumental: dto.instrumental ?? false,
                syncedLyricsRaw: synced,
                plainLyrics: dto.plainLyrics
            )
        }

        // Fallback to Simplified Chinese query if Traditional query returned nothing
        if candidates.isEmpty {
            let simplified = toSimplifiedChinese(trimmed)
            if simplified != trimmed {
                return try await searchCandidates(query: simplified)
            }
        }

        // Put synced lyrics candidates at the top
        candidates.sort { lhs, rhs in
            if lhs.hasSyncedLyrics != rhs.hasSyncedLyrics {
                return lhs.hasSyncedLyrics && !rhs.hasSyncedLyrics
            }
            return lhs.id < rhs.id
        }
        return candidates
    }

    /// Saves a user-selected candidate to memory + disk cache for this track.
    public func saveUserSelection(_ candidate: LyricsCandidate, for track: TrackInfo) -> LyricsResult {
        let synced = candidate.syncedLyricsRaw.map { LRCParser.parse($0) } ?? []
        let result = LyricsResult(
            syncedLines: synced,
            plainLyrics: candidate.plainLyrics,
            isInstrumental: candidate.isInstrumental,
            source: "手動指定"
        )
        saveToCache(result, key: track.cacheKey)
        return result
    }

    public func clearCache() {
        memoryCache.removeAll()
        if let dir = cacheDirectory {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Network Queries

    private func fetchExact(track: TrackInfo) async throws -> LyricsResult? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        if !track.album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: track.album))
        }
        if track.duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        let (data, status) = try await performGET(url: url)
        guard status == 200 else { return nil }

        let decoded = try JSONDecoder().decode(LRCLibResponse.self, from: data)
        return convert(decoded, source: "LRCLIB")
    }

    private func fetchViaSearch(title: String, artist: String, targetDuration: TimeInterval) async throws -> LyricsResult? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        let (data, status) = try await performGET(url: url)
        guard status == 200 else { return nil }

        let results = try JSONDecoder().decode([LRCLibResponse].self, from: data)
        return pickBestMatch(from: results, targetDuration: targetDuration, source: "LRCLIB")
    }

    private func fetchViaKeyword(query: String, targetDuration: TimeInterval) async throws -> LyricsResult? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query)]

        guard let url = components.url else { return nil }
        let (data, status) = try await performGET(url: url)
        guard status == 200 else { return nil }

        let results = try JSONDecoder().decode([LRCLibResponse].self, from: data)
        return pickBestMatch(from: results, targetDuration: targetDuration, source: "LRCLIB")
    }

    private func performGET(url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    private func pickBestMatch(
        from results: [LRCLibResponse],
        targetDuration: TimeInterval,
        source: String
    ) -> LyricsResult? {
        guard !results.isEmpty else { return nil }

        let syncedCandidates = results.filter { !($0.syncedLyrics ?? "").isEmpty }
        let pool = syncedCandidates.isEmpty ? results : syncedCandidates

        let best = pool.min { lhs, rhs in
            let lhsDiff = abs((lhs.duration ?? targetDuration) - targetDuration)
            let rhsDiff = abs((rhs.duration ?? targetDuration) - targetDuration)
            return lhsDiff < rhsDiff
        }

        guard let best else { return nil }
        return convert(best, source: source)
    }

    private func convert(_ dto: LRCLibResponse, source: String) -> LyricsResult? {
        if dto.instrumental == true {
            return LyricsResult(syncedLines: [], plainLyrics: nil, isInstrumental: true, source: source)
        }
        let synced = dto.syncedLyrics.map { LRCParser.parse($0) } ?? []
        if synced.isEmpty && (dto.plainLyrics ?? "").isEmpty {
            return nil
        }
        return LyricsResult(
            syncedLines: synced,
            plainLyrics: dto.plainLyrics,
            isInstrumental: false,
            source: source
        )
    }

    // MARK: - Disk Cache

    private func cacheFileURL(for key: String) -> URL? {
        guard let dir = cacheDirectory else { return nil }
        let safeName = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return dir.appendingPathComponent("\(safeName).json")
    }

    private func saveToCache(_ result: LyricsResult, key: String) {
        memoryCache[key] = result
        guard let url = cacheFileURL(for: key) else { return }
        if let data = try? JSONEncoder().encode(result) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadFromDisk(key: String) -> LyricsResult? {
        guard let url = cacheFileURL(for: key),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(LyricsResult.self, from: data)
        else { return nil }
        return result
    }

    // MARK: - String Normalization Helpers

    private func cleanTitle(_ title: String) -> String {
        let pattern = #"\s*[\(\[（【][^\)\]）】]*[\)\]）】]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return title
        }
        let range = NSRange(title.startIndex..., in: title)
        let stripped = regex.stringByReplacingMatches(in: title, options: [], range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? title : stripped
    }

    private func extractPrimaryArtist(_ artist: String) -> String {
        let separators = [",", "&", "feat.", "ft.", "、", "/"]
        var result = artist
        for sep in separators {
            if let range = result.range(of: sep, options: .caseInsensitive) {
                result = String(result[..<range.lowerBound])
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func toSimplifiedChinese(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    /// Converts Simplified Chinese text to Traditional Chinese for Taiwan/HK display.
    public static func toTraditionalChinese(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
    }
}
