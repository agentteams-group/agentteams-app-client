import ATCore
import Foundation
import ZIPFoundation

enum PresentationPreview {
    // Some generated, single-layout decks link the layout directly to a theme.
    // Only retry this shape after the system importer rejects the original.
    static func compatibleCopy(_ url: URL) async throws -> FileDownload? {
        guard url.pathExtension.lowercased() == "pptx" else { return nil }
        let archive = try Archive(url:url,accessMode:.read)
        var parts = [String:String]()
        var remaining = 16 * 1024 * 1024
        for entry in archive {
            try Task.checkCancellation()
            let path = entry.path
            guard parts.count < 512, entry.type == .file, path.utf8.count <= 256,
                  path.hasSuffix(".xml") || path.hasSuffix(".rels"),
                  path.components(separatedBy:"/").allSatisfy(WorkspaceFile.safeName),
                  parts[path] == nil,
                  entry.uncompressedSize <= remaining else { return nil }
            var bytes = Data()
            let crc = try archive.extract(entry) { chunk in
                guard chunk.count <= remaining else { throw CocoaError(.fileReadTooLarge) }
                remaining -= chunk.count
                bytes.append(chunk)
            }
            guard bytes.count == entry.uncompressedSize, crc == entry.checksum,
                  let xml = String(data:bytes,encoding:.utf8) else { return nil }
            parts[path] = xml
        }
        let layout = "ppt/slideLayouts/_rels/slideLayout1.xml.rels"
        let relations = "ppt/_rels/presentation.xml.rels"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let theme = #"/theme" Target="../theme/theme1.xml""#
        guard parts["ppt/slideLayouts/slideLayout1.xml"]?.contains(#"type="blank""#) == true,
              parts["ppt/slideLayouts/slideLayout2.xml"] == nil,
              parts[layout]?.contains(theme) == true, parts["ppt/theme/theme1.xml"] != nil,
              parts["ppt/slides/slide1.xml"] != nil,
              let presentation = parts["ppt/presentation.xml"], presentation.contains("<sld:sldIdLst>"),
              let links = parts[relations], links.contains("</Relationships>"),
              parts["[Content_Types].xml"]?.contains("</Types>") == true else { return nil }
        parts[layout] = parts[layout]?.replacingOccurrences(of:theme,with:#"/slideMaster" Target="../slideMasters/slideMaster1.xml""#)

        // The same exporter can omit all per-slide relationships. Never replace existing ones.
        for path in parts.keys where path.hasPrefix("ppt/slides/slide") && path.hasSuffix(".xml") {
            let target = "ppt/slides/_rels/" + (path as NSString).lastPathComponent + ".rels"
            guard parts[target] == nil else { continue }
            parts[target] = """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="\(rel)/slideLayout" Target="../slideLayouts/slideLayout1.xml"/></Relationships>
            """
        }

        if parts["ppt/slideMasters/slideMaster1.xml"] != nil {
            // Some exporters append a master after the slide list but leave the blank layout detached.
            // Preserve the existing master, relationship IDs and content type.
            guard parts["ppt/slideMasters/slideMaster2.xml"] == nil,
                  links.contains(#"/slideMaster" Target="slideMasters/slideMaster1.xml""#),
                  parts["ppt/slideMasters/_rels/slideMaster1.xml.rels"]?.contains("../slideLayouts/slideLayout1.xml") == true,
                  let start = presentation.range(of:"<sld:sldMasterIdLst>"),
                  let end = presentation.range(of:"</sld:sldMasterIdLst>",range:start.upperBound..<presentation.endIndex)
            else { return nil }
            let range = start.lowerBound..<end.upperBound
            var ordered = presentation.replacingCharacters(in:range,with:"")
            guard let slides = ordered.range(of:"<sld:sldIdLst>") else { return nil }
            ordered.insert(contentsOf:presentation[range],at:slides.lowerBound)
            parts["ppt/presentation.xml"] = ordered
            return try preview(parts,name:url.lastPathComponent)
        }
        guard !parts.keys.contains(where:{ $0.hasPrefix("ppt/slideMasters/") }),
              !presentation.contains("sldMasterId"), !links.contains("rIdMaster") else { return nil }

        parts["ppt/presentation.xml"] = presentation.replacingOccurrences(of:"<sld:sldIdLst>",with:
            #"<sld:sldMasterIdLst><sld:sldMasterId id="2147483648" r:id="rIdMaster"/></sld:sldMasterIdLst><sld:sldIdLst>"#)
        parts[relations] = parts[relations]?.replacingOccurrences(of:"</Relationships>",with:
            #"<Relationship Id="rIdMaster" Type="\#(rel)/slideMaster" Target="slideMasters/slideMaster1.xml"/></Relationships>"#)
        parts["[Content_Types].xml"] = parts["[Content_Types].xml"]?.replacingOccurrences(of:"</Types>",with:
            #"<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/></Types>"#)
        parts["ppt/slideMasters/slideMaster1.xml"] = """
        <p:sldMaster xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="\(rel)">
        <p:cSld><p:spTree><p:nvGrpSpPr/><p:grpSpPr/></p:spTree></p:cSld>
        <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
        <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """
        parts["ppt/slideMasters/_rels/slideMaster1.xml.rels"] = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="\(rel)/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
        <Relationship Id="rId2" Type="\(rel)/theme" Target="../theme/theme1.xml"/></Relationships>
        """

        return try preview(parts,name:url.lastPathComponent)
    }

    private static func preview(_ parts: [String:String], name: String) throws -> FileDownload? {
        let output = try Archive(accessMode:.create)
        var shapeID = 1
        for (path,xml) in parts {
            try Task.checkCancellation()
            let bytes = Data((path.hasPrefix("ppt/slides/slide") ? normalizedSlide(xml,shapeID:&shapeID) : xml).utf8)
            try output.addEntry(with:path,type:.file,uncompressedSize:Int64(bytes.count),compressionMethod:.deflate) {
                bytes.subdata(in:Int($0)..<(Int($0) + $1))
            }
        }
        guard let data = output.data else { return nil }
        return try FileDownload(previewing:data,name:name)
    }

    private static func normalizedSlide(_ xml: String, shapeID: inout Int) -> String {
        var slide = xml
        // This exporter reuses ID 1 for every rectangle and overflows UInt32 for text.
        // Only renumber its plain drawings without references to other shape IDs.
        if xml.contains(#"<sld:cNvPr id="1" name="Rect""#),
           !xml.contains("spid="), !xml.contains("Cxn"), !xml.contains("timing"),
           xml.contains(#/<sld:cNvPr id="\d{11,}" name="TextBox"/#) {
            slide = xml.replacing(#/<sld:cNvPr id="\d+"/#) { _ in
                shapeID += 1
                return "<sld:cNvPr id=\"\(shapeID)\""
            }
        }
        let drawing = #" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main""#
        if let root = slide.range(of:"<sld:sld "), let end = slide[root.upperBound...].firstIndex(of:">"),
           let first = slide.range(of:drawing,range:root.lowerBound..<end),
           let second = slide.range(of:drawing,range:first.upperBound..<end) {
            slide.removeSubrange(second)
        }
        return slide.replacingOccurrences(of:"<sld:r>",with:"<a:r>")
            .replacingOccurrences(of:"</sld:r>",with:"</a:r>")
            .replacingOccurrences(of:"><a:b />",with:#" b="1">"#)
    }
}
