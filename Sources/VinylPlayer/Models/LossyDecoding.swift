import Foundation

/// v0.3: Spotify payloads are volatile — queue items can be non-track objects
/// (episodes, local files), search/playlist shapes vary, images arrays come and
/// go. A strict whole-payload decode turns any of that into a DecodingError the
/// user sees as "The data couldn't be read because it isn't in the correct
/// format". Every list endpoint therefore decodes element-by-element and skips
/// whatever fails instead of failing the whole response.
extension JSONDecoder {
    /// Decode a JSON array one element at a time, silently skipping elements
    /// that don't match `T`. Returns [] if `data` isn't a JSON array at all.
    func lossyArray<T: Decodable>(_ type: T.Type, from data: Data) -> [T] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        var result: [T] = []
        result.reserveCapacity(array.count)
        for element in array {
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let value = try? decode(type, from: elementData)
            else { continue }
            result.append(value)
        }
        return result
    }
}

/// Shared lenient decoding plumbing for Spotify JSON (used by SpotifyService).
enum SpotifyJSON {
    /// Pull `{"items": [...]}` out of a paging envelope and decode lossily.
    static func items<T: Decodable>(_ type: T.Type, from data: Data) -> [T] {
        items(type, in: object(from: data))
    }

    /// Same, when the envelope is already a parsed dictionary.
    static func items<T: Decodable>(_ type: T.Type, in object: [String: Any]) -> [T] {
        guard let array = object["items"] as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: array)
        else { return [] }
        return JSONDecoder().lossyArray(type, from: data)
    }

    static func object(from data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
