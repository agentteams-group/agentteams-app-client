import SwiftUI
import ATCore

// Compare the actual component with the authenticated image in one invisible window.
// Neither the bitmap nor the user's profile goes to disk.
@MainActor func checkAvatarView(_ store:Workspace,key:Portrait,image:PortraitImage,size:CGFloat = 34) async throws {
    let view = NSHostingView(rootView:HStack(spacing:0) {
        Avatar(store:store,name:"A",pictures:[key],size:size).environment(\.scenePhase,.inactive)
        Image(decorative:image.frames[0],scale:2).resizable().scaledToFill()
            .frame(width:size,height:size).background(Color.chosen).clipped()
    }.frame(width:size*2,height:size))
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:size*2,height:size),styleMask:.borderless,backing:.buffered,defer:false)
    window.alphaValue = 0
    window.contentView = view
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    for _ in 0..<40 {
        try await Task.sleep(for:.milliseconds(50))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw APIError.invalidResponse }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let edge = bitmap.pixelsHigh
        guard edge > 0,bitmap.pixelsWide == edge * 2 else { throw APIError.invalidResponse }
        var matches = 0
        // Sample the interior so antialiasing of rounded corners cannot affect the check.
        for row in 1...7 {
            for column in 1...7 {
                let x = column * edge / 8, y = row * edge / 8
                if let left = bitmap.colorAt(x:x,y:y),left.alphaComponent > 0.9,
                   left == bitmap.colorAt(x:x+edge,y:y) { matches += 1 }
            }
        }
        if matches >= 47 { return }
    }
    print("FAIL · native avatar did not match the authenticated Dashboard image")
    throw APIError.invalidResponse
}
