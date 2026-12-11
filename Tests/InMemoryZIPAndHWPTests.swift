// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Compression
import Foundation

enum InMemoryZIPAndHWPTests {
    static func run(_ suite: TestSuite) {
        // 1. Path safety checks (zip-slip protection)
        suite.expect(InMemoryZIPReader.isSafeRelativePath("Contents/section0.xml"),
                     "accepts normal relative archive entry path")
        suite.expect(!InMemoryZIPReader.isSafeRelativePath("../evil.txt"),
                     "rejects parent directory traversal in ZIP entry")
        suite.expect(!InMemoryZIPReader.isSafeRelativePath("a/../../etc/passwd"),
                     "rejects nested parent directory traversal in ZIP entry")
        suite.expect(!InMemoryZIPReader.isSafeRelativePath("/etc/passwd"),
                     "rejects absolute path in ZIP entry")
        suite.expect(!InMemoryZIPReader.isSafeRelativePath("dir\\evil.txt"),
                     "rejects backslash path in ZIP entry")

        // 2. Stored & raw-DEFLATE round-trip via InMemoryZIPReader
        let helloBytes = Data("Hello MacSuite 한글 테스트!".utf8)
        let deflated = deflateRaw(helloBytes)!
        let goodZip = buildZIP(entries: [
            (name: "plain.txt", data: helloBytes, method: 0, flags: 0),
            (name: "compressed.txt", data: deflated, method: 8, flags: 0),
        ], uncompressedSizes: [helloBytes.count, helloBytes.count])

        let entries = (try? InMemoryZIPReader.listEntries(in: goodZip)) ?? []
        suite.expect(entries.count == 2, "lists both stored and deflated entries from central directory")
        if entries.count == 2 {
            let plainOut = try? InMemoryZIPReader.readEntry(entries[0], from: goodZip)
            let deflOut = try? InMemoryZIPReader.readEntry(entries[1], from: goodZip)
            suite.expect(plainOut == helloBytes && deflOut == helloBytes,
                         "reads stored and deflated entries identically in memory")
        }

        // 3. Adversarial ZIP: zip-slip path & encrypted flag & compression ratio bomb
        let slipZip = buildZIP(entries: [
            (name: "../escape.json", data: Data("{}".utf8), method: 0, flags: 0),
        ], uncompressedSizes: [2])
        do {
            _ = try InMemoryZIPReader.listEntries(in: slipZip)
            suite.expect(false, "zip-slip archive must throw unsafeEntryPath")
        } catch InMemoryZIPReader.ZIPError.unsafeEntryPath {
            suite.expect(true, "rejects zip-slip entry path at central directory scan")
        } catch {
            suite.expect(false, "unexpected zip-slip error: \(error)")
        }

        let encZip = buildZIP(entries: [
            (name: "secret.txt", data: Data("abc".utf8), method: 0, flags: 0x0001),
        ], uncompressedSizes: [3])
        do {
            _ = try InMemoryZIPReader.listEntries(in: encZip)
            suite.expect(false, "encrypted entry must be rejected")
        } catch InMemoryZIPReader.ZIPError.encryptedEntry {
            suite.expect(true, "rejects encrypted ZIP entry cleanly")
        } catch {
            suite.expect(false, "unexpected encrypted entry error: \(error)")
        }

        // 256 KB of zeroes compresses to ~280 bytes (~900x ratio) -> exceeds 100x ratio limit
        let zeroes = Data(repeating: 0, count: 256 * 1024)
        if let bombPayload = deflateRaw(zeroes) {
            do {
                _ = try InMemoryZIPReader.inflateRawDeflate(
                    bombPayload,
                    maxOutputBytes: 1024 * 1024,
                    maxCompressionRatio: 100.0
                )
                suite.expect(false, "compression ratio bomb must abort")
            } catch InMemoryZIPReader.ZIPError.compressionRatioExceeded {
                suite.expect(true, "aborts high-ratio deflate bomb via streaming ratio cap")
            } catch {
                suite.expect(false, "unexpected ratio bomb error: \(error)")
            }
        }

        // 4. Synthetic HWPX document (spine order, Korean text, table, XSS escaping, DOCX/RTF export)
        let hpf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opf:package>
          <opf:manifest>
            <opf:item id="s1" href="section1.xml"/>
            <opf:item id="s0" href="section0.xml"/>
          </opf:manifest>
          <opf:spine>
            <opf:itemref idref="s0"/>
            <opf:itemref idref="s1"/>
          </opf:spine>
        </opf:package>
        """
        let sec0 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <hs:sec xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">
          <hp:p><hp:run><hp:t>안녕하세요 &lt;script&gt;alert(1)&lt;/script&gt;</hp:t></hp:run></hp:p>
          <hp:tbl>
            <hp:tr>
              <hp:tc><hp:p><hp:run><hp:t>항목</hp:t></hp:run></hp:p></hp:tc>
              <hp:tc><hp:p><hp:run><hp:t>값</hp:t></hp:run></hp:p></hp:tc>
            </hp:tr>
            <hp:tr>
              <hp:tc><hp:p><hp:run><hp:t>MacSuite</hp:t></hp:run></hp:p></hp:tc>
              <hp:tc><hp:p><hp:run><hp:t>v1.3.0</hp:t></hp:run></hp:p></hp:tc>
            </hp:tr>
          </hp:tbl>
        </hs:sec>
        """
        let sec1 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <hs:sec xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">
          <hp:p><hp:run><hp:t>두 번째 섹션</hp:t></hp:run></hp:p>
        </hs:sec>
        """
        let hwpxData = buildZIP(entries: [
            (name: "Contents/content.hpf", data: Data(hpf.utf8), method: 0, flags: 0),
            (name: "Contents/section1.xml", data: Data(sec1.utf8), method: 0, flags: 0),
            (name: "Contents/section0.xml", data: deflateRaw(Data(sec0.utf8))!, method: 8, flags: 0),
        ], uncompressedSizes: [hpf.utf8.count, sec1.utf8.count, sec0.utf8.count])

        if let doc = try? HWPDocumentSupport.extract(from: hwpxData, title: "TestHWPX") {
            let plain = doc.plainText()
            let md = doc.markdown()
            let html = doc.safeHTML()
            suite.expect(doc.formatLabel == "HWPX", "auto-detects HWPX format")
            suite.expect(plain.contains("안녕하세요") && plain.contains("두 번째 섹션"),
                         "extracts Korean paragraphs across HWPX sections")
            if let r1 = plain.range(of: "안녕하세요"), let r2 = plain.range(of: "두 번째 섹션") {
                suite.expect(r1.lowerBound < r2.lowerBound, "follows content.hpf spine order")
            }
            suite.expect(md.contains("| 항목 | 값 |") && md.contains("| MacSuite | v1.3.0 |"),
                         "renders HWPX tables cleanly into Markdown")
            suite.expect(!html.contains("<script>") && html.contains("&lt;script&gt;") && html.contains("@page { size: A4;"),
                         "HTML-escapes untrusted HWPX text to prevent XSS and includes A4 print CSS")
            let attr = doc.attributedString()
            let rtfData = try? attr.data(
                from: NSRange(location: 0, length: attr.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            suite.expect((rtfData?.count ?? 0) > 64, "exports HWPX NSAttributedString to RTF directly")
        } else {
            suite.expect(false, "failed to parse valid synthetic HWPX")
        }

        // 4b. HWPX merged cell spans (colSpan / rowSpan)
        let mergedSec = """
        <?xml version="1.0" encoding="UTF-8"?>
        <hs:sec xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">
          <hp:tbl>
            <hp:tr>
              <hp:tc><hp:cellSpan colSpan="2" rowSpan="1"/><hp:p><hp:run><hp:t>병합 헤더</hp:t></hp:run></hp:p></hp:tc>
            </hp:tr>
            <hp:tr>
              <hp:tc><hp:p><hp:run><hp:t>좌</hp:t></hp:run></hp:p></hp:tc>
              <hp:tc><hp:p><hp:run><hp:t>우</hp:t></hp:run></hp:p></hp:tc>
            </hp:tr>
          </hp:tbl>
        </hs:sec>
        """
        let mergedZIP = buildZIP(entries: [
            (name: "Contents/section0.xml", data: Data(mergedSec.utf8), method: 0, flags: 0),
        ], uncompressedSizes: [mergedSec.utf8.count])
        if let mergedDoc = try? HWPDocumentSupport.extract(from: mergedZIP, title: "Merged") {
            let mergedHTML = mergedDoc.safeHTML()
            suite.expect(mergedHTML.contains("<td colspan=\"2\">병합 헤더</td>"),
                         "preserves HWPX cellSpan colSpan/rowSpan attributes in safeHTML")
        } else {
            suite.expect(false, "failed to parse HWPX with merged table cells")
        }

        // 5. HWP v5 HWPTAG_PARA_TEXT decoder (UTF-16LE + 8-unit inline/extended controls + surrogate pair)
        var units: [UInt16] = []
        units.append(contentsOf: "한글".utf16)
        // Extended control 11 (8 UTF-16 units total)
        units.append(contentsOf: [11, 0xAAAA, 0xBBBB, 0xCCCC, 0xDDDD, 0xEEEE, 0xFFFF, 11])
        // Inline tab control 9 (8 UTF-16 units total -> emits \t)
        units.append(contentsOf: [9, 0, 0, 0, 0, 0, 0, 9])
        // Line break 10 -> emits \n
        units.append(10)
        // Surrogate pair emoji 🎵 (U+1F3B5 -> 0xD83C, 0xDFB5)
        units.append(contentsOf: [0xD83C, 0xDFB5])
        units.append(contentsOf: "완료".utf16)
        units.append(13) // para break

        var paraBytes: [UInt8] = []
        for u in units {
            paraBytes.append(UInt8(u & 0xFF))
            paraBytes.append(UInt8(u >> 8))
        }
        let decodedPara = HWPDocumentSupport.decodeHWPParaText(paraBytes, offset: 0, length: paraBytes.count)
        suite.expect(decodedPara == "한글\t\n🎵완료",
                     "decodes HWP v5 tag-67 Korean text, 8-unit inline/extended controls, line break, and emoji")

        // 6. Synthetic HWP v5 OLE2 CFBF end-to-end (compressed stream, password flag, distribution flag, cycle)
        let recordHeader: UInt32 = 67 | (0 << 10) | (UInt32(paraBytes.count) << 20)
        var rawSection = Data()
        appendUInt32LE(&rawSection, recordHeader)
        rawSection.append(contentsOf: paraBytes)
        let compressedSection = deflateRaw(rawSection)!

        let validHWP = buildMinimalHWPv5OLE2(flags: 0x01, sectionPayload: compressedSection, fatCycle: false)
        if let hwpDoc = try? HWPDocumentSupport.extract(from: validHWP, title: "Sample") {
            suite.expect(hwpDoc.formatLabel == "HWP v5" && hwpDoc.plainText().contains("한글") && hwpDoc.plainText().contains("완료"),
                         "parses compressed HWP v5 OLE2 CFBF document end-to-end")
        } else {
            suite.expect(false, "failed to parse valid synthetic HWP v5 OLE2")
        }

        let pwHWP = buildMinimalHWPv5OLE2(flags: 0x03, sectionPayload: compressedSection, fatCycle: false)
        do {
            _ = try HWPDocumentSupport.extract(from: pwHWP)
            suite.expect(false, "password-protected HWP must throw")
        } catch HWPDocumentSupport.HWPError.passwordProtected {
            suite.expect(true, "detects password-protected HWP v5 flag cleanly")
        } catch {
            suite.expect(false, "unexpected password HWP error: \(error)")
        }

        let distHWP = buildMinimalHWPv5OLE2(flags: 0x05, sectionPayload: compressedSection, fatCycle: false)
        do {
            _ = try HWPDocumentSupport.extract(from: distHWP)
            suite.expect(false, "distribution HWP must throw")
        } catch HWPDocumentSupport.HWPError.distributionProtected {
            suite.expect(true, "detects distribution-protected HWP v5 flag cleanly")
        } catch {
            suite.expect(false, "unexpected distribution HWP error: \(error)")
        }

        let cyclicHWP = buildMinimalHWPv5OLE2(flags: 0x01, sectionPayload: compressedSection, fatCycle: true)
        do {
            _ = try HWPDocumentSupport.extract(from: cyclicHWP)
            suite.expect(false, "cyclic OLE2 FAT must throw corruptedStructure")
        } catch HWPDocumentSupport.HWPError.corruptedStructure {
            suite.expect(true, "terminates immediately on adversarial OLE2 FAT cycle")
        } catch {
            suite.expect(false, "unexpected cyclic OLE2 error: \(error)")
        }

        // 7. Legacy HWP97 detection
        let legacyData = Data("HWP Document File V3.00 \u{1A}\u{01}\u{02}".utf8)
        do {
            _ = try HWPDocumentSupport.extract(from: legacyData)
            suite.expect(false, "legacy HWP97 must throw .legacyHWP97")
        } catch HWPDocumentSupport.HWPError.legacyHWP97 {
            suite.expect(true, "detects legacy HWP 97 V3.00 signature for LibreOffice fallback")
        } catch {
            suite.expect(false, "unexpected legacy HWP error: \(error)")
        }
    }

    // MARK: - Synthetic Fixture Builders

    private static func deflateRaw(_ input: Data) -> Data? {
        if input.isEmpty { return Data() }
        let dstCap = max(64, input.count + 1024)
        var dst = [UInt8](repeating: 0, count: dstCap)
        let written = input.withUnsafeBytes { rawBuf -> Int in
            guard let srcPtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(&dst, dstCap, srcPtr, input.count, nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else { return nil }
        return Data(dst[0..<written])
    }

    private static func buildZIP(
        entries: [(name: String, data: Data, method: UInt16, flags: UInt16)],
        uncompressedSizes: [Int]
    ) -> Data {
        var out = Data()
        var centralDir = Data()
        var offsets: [UInt32] = []

        for (i, entry) in entries.enumerated() {
            offsets.append(UInt32(out.count))
            let nameBytes = Data(entry.name.utf8)
            appendUInt32LE(&out, 0x0403_4b50)
            appendUInt16LE(&out, 20)
            appendUInt16LE(&out, entry.flags)
            appendUInt16LE(&out, entry.method)
            appendUInt16LE(&out, 0)
            appendUInt16LE(&out, 0)
            appendUInt32LE(&out, 0) // crc ignored by reader
            appendUInt32LE(&out, UInt32(entry.data.count))
            appendUInt32LE(&out, UInt32(uncompressedSizes[i]))
            appendUInt16LE(&out, UInt16(nameBytes.count))
            appendUInt16LE(&out, 0)
            out.append(nameBytes)
            out.append(entry.data)
        }

        let cdOffset = UInt32(out.count)
        for (i, entry) in entries.enumerated() {
            let nameBytes = Data(entry.name.utf8)
            appendUInt32LE(&centralDir, 0x0201_4b50)
            appendUInt16LE(&centralDir, 20)
            appendUInt16LE(&centralDir, 20)
            appendUInt16LE(&centralDir, entry.flags)
            appendUInt16LE(&centralDir, entry.method)
            appendUInt16LE(&centralDir, 0)
            appendUInt16LE(&centralDir, 0)
            appendUInt32LE(&centralDir, 0)
            appendUInt32LE(&centralDir, UInt32(entry.data.count))
            appendUInt32LE(&centralDir, UInt32(uncompressedSizes[i]))
            appendUInt16LE(&centralDir, UInt16(nameBytes.count))
            appendUInt16LE(&centralDir, 0)
            appendUInt16LE(&centralDir, 0)
            appendUInt16LE(&centralDir, 0)
            appendUInt16LE(&centralDir, 0)
            appendUInt32LE(&centralDir, 0)
            appendUInt32LE(&centralDir, offsets[i])
            centralDir.append(nameBytes)
        }
        out.append(centralDir)

        appendUInt32LE(&out, 0x0605_4b50)
        appendUInt16LE(&out, 0)
        appendUInt16LE(&out, 0)
        appendUInt16LE(&out, UInt16(entries.count))
        appendUInt16LE(&out, UInt16(entries.count))
        appendUInt32LE(&out, UInt32(centralDir.count))
        appendUInt32LE(&out, cdOffset)
        appendUInt16LE(&out, 0)
        return out
    }

    /// Builds a valid minimal 512-byte-sector OLE2 CFBF container with:
    /// Sector 0 = FAT, Sector 1 = Directory (4 entries), Sector 2 = FileHeader, Sector 3 = BodyText/Section0.
    private static func buildMinimalHWPv5OLE2(flags: UInt32, sectionPayload: Data, fatCycle: Bool) -> Data {
        let sectorSize = 512
        var header = Data(repeating: 0, count: sectorSize)
        let magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        header.replaceSubrange(0..<8, with: magic)
        writeUInt16LE(&header, 0x003E, at: 24)
        writeUInt16LE(&header, 0x0003, at: 26)
        writeUInt16LE(&header, 0xFFFE, at: 28)
        writeUInt16LE(&header, 9, at: 30)  // 512-byte sectors
        writeUInt16LE(&header, 6, at: 32)  // 64-byte mini sectors
        writeUInt32LE(&header, 1, at: 44)  // 1 FAT sector
        writeUInt32LE(&header, 1, at: 48)  // first dir sector = 1
        writeUInt32LE(&header, 0, at: 56)  // miniStreamCutoff = 0 (all streams in regular FAT)
        writeUInt32LE(&header, 0xFFFF_FFFE, at: 60) // no MiniFAT
        writeUInt32LE(&header, 0, at: 64)
        writeUInt32LE(&header, 0xFFFF_FFFE, at: 68) // no extra DIFAT
        writeUInt32LE(&header, 0, at: 72)
        for i in 0..<109 {
            writeUInt32LE(&header, i == 0 ? 0 : 0xFFFF_FFFF, at: 76 + i * 4)
        }

        // Sector 0: FAT
        var fat = Data(repeating: 0xFF, count: sectorSize)
        writeUInt32LE(&fat, 0xFFFF_FFFD, at: 0)  // sector 0 = FATSECT
        writeUInt32LE(&fat, fatCycle ? 2 : 0xFFFF_FFFE, at: 4) // dir sector
        writeUInt32LE(&fat, fatCycle ? 1 : 0xFFFF_FFFE, at: 8) // FileHeader
        writeUInt32LE(&fat, 0xFFFF_FFFE, at: 12) // Section0

        // Sector 1: Directory (4 entries x 128 bytes)
        var dir = Data(repeating: 0, count: sectorSize)
        // Entry 0: Root Entry (child = 1)
        writeDirEntry(&dir, index: 0, name: "Root Entry", type: 5, left: -1, right: -1, child: 1, start: 0xFFFF_FFFE, size: 0)
        // Entry 1: FileHeader (right sibling = 2)
        writeDirEntry(&dir, index: 1, name: "FileHeader", type: 2, left: -1, right: 2, child: -1, start: 2, size: 256)
        // Entry 2: BodyText storage (child = 3)
        writeDirEntry(&dir, index: 2, name: "BodyText", type: 1, left: -1, right: -1, child: 3, start: 0, size: 0)
        // Entry 3: Section0 stream
        writeDirEntry(&dir, index: 3, name: "Section0", type: 2, left: -1, right: -1, child: -1, start: 3, size: UInt32(sectionPayload.count))

        // Sector 2: FileHeader (256 bytes padded to 512)
        var fileHeader = Data(repeating: 0, count: sectorSize)
        let sig = Array("HWP Document File".utf8)
        fileHeader.replaceSubrange(0..<sig.count, with: sig)
        writeUInt32LE(&fileHeader, flags, at: 36)

        // Sector 3: Section0 payload padded to 512
        var secSector = Data(repeating: 0, count: sectorSize)
        secSector.replaceSubrange(0..<min(sectionPayload.count, sectorSize), with: sectionPayload.prefix(sectorSize))

        var full = Data()
        full.append(header)
        full.append(fat)
        full.append(dir)
        full.append(fileHeader)
        full.append(secSector)
        return full
    }

    private static func writeDirEntry(
        _ dir: inout Data,
        index: Int,
        name: String,
        type: UInt8,
        left: Int32,
        right: Int32,
        child: Int32,
        start: UInt32,
        size: UInt32
    ) {
        let base = index * 128
        let units = Array(name.utf16) + [0]
        for (i, u) in units.enumerated() {
            writeUInt16LE(&dir, u, at: base + i * 2)
        }
        writeUInt16LE(&dir, UInt16(units.count * 2), at: base + 64)
        dir[base + 66] = type
        dir[base + 67] = 1
        writeUInt32LE(&dir, UInt32(bitPattern: left), at: base + 68)
        writeUInt32LE(&dir, UInt32(bitPattern: right), at: base + 72)
        writeUInt32LE(&dir, UInt32(bitPattern: child), at: base + 76)
        writeUInt32LE(&dir, start, at: base + 116)
        writeUInt32LE(&dir, size, at: base + 120)
    }

    private static func appendUInt16LE(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }

    private static func writeUInt16LE(_ data: inout Data, _ v: UInt16, at offset: Int) {
        data[offset] = UInt8(v & 0xFF)
        data[offset + 1] = UInt8((v >> 8) & 0xFF)
    }

    private static func writeUInt32LE(_ data: inout Data, _ v: UInt32, at offset: Int) {
        data[offset] = UInt8(v & 0xFF)
        data[offset + 1] = UInt8((v >> 8) & 0xFF)
        data[offset + 2] = UInt8((v >> 16) & 0xFF)
        data[offset + 3] = UInt8((v >> 24) & 0xFF)
    }
}
