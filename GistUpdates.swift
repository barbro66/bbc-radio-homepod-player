import Foundation

enum GistUpdates {
    static let source = URL(string:"https://api.github.com/gists/67089b959e4fa898af69fea59ad74bc3")!
    struct Gist: Decodable {
        struct File: Decodable { let content: String; let truncated: Bool? }
        let files: [String:File]
    }
    static func parse(_ data:Data, stations:[Station]) throws -> [Station] {
        let gist = try JSONDecoder().decode(Gist.self,from:data)
        guard let file = gist.files["BBC-Radio-HLS.m3u"], file.truncated != true else { throw URLError(.cannotParseResponse) }
        var result = [String:Station]()
        for line in file.content.split(whereSeparator: { $0.isNewline }) {
            let raw = line.trimmingCharacters(in:.whitespaces)
            guard raw.range(of:#"^https?://as-hls-ww-live\.akamaized\.net/pool_[0-9]+/live/ww/[a-z0-9_]+/[a-z0-9_]+\.isml/[a-z0-9_]+-audio(%3[dD]|=)96000\.norewind\.m3u8$"#,options:.regularExpression) != nil else { continue }
            let parts = raw.split(separator:"/")
            let id = String(parts[5])
            guard let station = stations.first(where: { $0.id == id }),
                  parts[6] == id + ".isml", parts[7].hasPrefix(id + "-audio") else { continue }
            let normalized = "https://as-hls-ww-live.akamaized.net/\(parts[2])/live/ww/\(id)/\(id).isml/\(id)-audio%3d96000.norewind.m3u8"
            if let url = URL(string:normalized) { result[id] = Station(id:id,name:station.name,url:url) }
        }
        guard !result.isEmpty else { throw URLError(.cannotParseResponse) }
        return stations.compactMap { result[$0.id] }
    }
    static func check(_ stations:[Station]) async throws -> (Int,[Station]) {
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        func fetch(_ url:URL) async throws -> Data {
            var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
            request.setValue("BBC-Radio-HomePod-Player",forHTTPHeaderField:"User-Agent")
            let (data,response) = try await session.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.url?.host == url.host, data.count < 2_000_000 else { throw URLError(.badServerResponse) }
            return data
        }
        let found = try parse(await fetch(source),stations:stations)
        var changes = [Station]()
        for candidate in found where !stations.contains(where: { $0.id == candidate.id && $0.url == candidate.url }) {
            let playlist = String(decoding:try await fetch(candidate.url),as:UTF8.self)
            guard playlist.hasPrefix("#EXTM3U"), playlist.contains("#EXTINF:") else { throw URLError(.cannotDecodeContentData) }
            changes.append(candidate)
        }
        return (found.count,changes)
    }
}
