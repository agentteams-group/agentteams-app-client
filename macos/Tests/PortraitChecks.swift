import Foundation
import ATCore

func checkPortraits() throws {
    // Two 2x2 solid frames, 130 ms lime then 230 ms blue. Dashboard stores animated uploads as WebP.
    let webp = "UklGRogAAABXRUJQVlA4WAoAAAACAAAAAQAAAQAAQU5JTQYAAAD/////AABBTk1GKgAAAAAAAAAAAAEAAAEAAIIAAAJWUDhMEQAAAC8BQAAAB9D0Ilep/4GI6H8AAEFOTUYqAAAAAAAAAAAAAQAAAQAA5gAAAFZQOEwRAAAALwFAAAAHUKj21Lv/gYjofwAA"
    let gif = "R0lGODlhAgACAIAAAExpccjpSiH/C05FVFNDQVBFMi4wAwEAAAAh+QQFDQAAACwAAAAAAgACAAACAoxTACH5BAUXAAAALAAAAAACAAIAgExpcT1Q3gICjFMAOw=="
    for raw in [webp,gif] {
        guard let data = Data(base64Encoded:raw),let image = Portrait.thumbnail(data) else { throw APIError.invalidResponse }
        precondition(image.frames.count == 2 && image.frames[0].width == 2)
        precondition(image.index(at:0.1) == 0 && image.index(at:0.145) == 1)
        precondition(image.index(at:0.345) == 1 && image.index(at:0.37) == 0)
        let once = PortraitImage(frames:image.frames,ends:image.ends,loops:1)
        precondition(once.index(at:1) == 1)
        let bytes = image.frames.compactMap { $0.dataProvider?.data as Data? }
        precondition(bytes.count == 2 && bytes[0] != bytes[1])
    }
    precondition(Portrait.thumbnail(Data("invalid".utf8)) == nil)
    precondition(Portrait.thumbnail(Data(count:4*1024*1024+1)) == nil)
    print("PASS · animated WebP and GIF avatar pixels, frame timing, loop and invalid image guards")
}
