import XCTest
@testable import Uncoded

final class LeicaMakerNoteTests: XCTestCase {
    func testReadsM8InlineLongAndKeepsLowBits() throws {
        let fixture = Fixture()
        let meta = try read(fixture.tiff(fixture.m8()))
        XCTAssertNil(meta.lensModel)
        XCTAssertEqual(meta.leicaLensType?.layout, .leica2)
        XCTAssertEqual(meta.leicaLensType?.raw, 122)
        XCTAssertEqual(meta.leicaLensType.map { $0.raw & 3 }, 2)
    }

    func testReadsM9NoteRelativeSubdirectoryAndKeepsLowBits() throws {
        let fixture = Fixture()
        let meta = try read(fixture.tiff(fixture.m9()))
        XCTAssertNil(meta.lensModel)
        XCTAssertEqual(meta.leicaLensType?.layout, .leica4)
        XCTAssertEqual(meta.leicaLensType?.raw, 131)
        XCTAssertEqual(meta.leicaLensType.map { $0.raw & 3 }, 3)
    }

    func testRecognizesOnlyDocumentedLeica4MenuSelectionTuples() throws {
        let fixture = Fixture()
        let aliases: [UInt32] = [6, 9, 29, 31, 39]
        for id in aliases {
            let raw = id << 2
            let menu = try XCTUnwrap(read(fixture.tiff(fixture.m9(raw: raw))).leicaLensType)
            XCTAssertEqual(menu.raw, raw)
            XCTAssertTrue(menu.isMenuSelection)
            for lowBits in UInt32(1)...3 {
                let coded = try XCTUnwrap(read(fixture.tiff(fixture.m9(raw: raw | lowBits))).leicaLensType)
                XCTAssertFalse(coded.isMenuSelection)
            }
            let m8 = try XCTUnwrap(read(fixture.tiff(fixture.m8(raw: raw))).leicaLensType)
            XCTAssertFalse(m8.isMenuSelection)
        }
        let otherValues: [UInt32] = [0, 128]
        for raw in otherValues {
            let m9 = try XCTUnwrap(read(fixture.tiff(fixture.m9(raw: raw))).leicaLensType)
            XCTAssertFalse(m9.isMenuSelection, "Zero low bits alone do not mark a menu alias")
        }
    }

    func testM10HeaderAndNonLongLensTypeAreNotDecoded() throws {
        let fixture = Fixture()
        // Use BYTEs that would read as a known code if mistaken for a LONG.
        XCTAssertNil(try read(fixture.tiff(fixture.m8(version: 2, type: 1, count: 4))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m8(version: 2))).leicaLensType,
                     "The unsupported header alone is enough to reject it")
        XCTAssertNil(try read(fixture.tiff(fixture.m8(type: 1, count: 4))).leicaLensType,
                     "A supported header does not make four BYTEs a LONG")
        XCTAssertNil(try read(fixture.tiff(fixture.m8(count: 2))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m9(lensType: 1))).leicaLensType)
    }

    func testIgnoresTruncatedOrGarbageMakerNotes() throws {
        let fixture = Fixture()
        let note = fixture.m8()
        for length in 0..<note.count {
            let prefix = Data(note.prefix(length))
            // Short field with extra bytes still in the TIFF, and short file
            // that claims the full field length.
            XCTAssertNil(try read(fixture.tiff(note, noteLength: UInt32(length))).leicaLensType, "\(length)")
            XCTAssertNil(try read(fixture.tiff(prefix, noteLength: UInt32(note.count))).leicaLensType, "\(length)")
        }
        let garbage = Data(repeating: 0xFF, count: note.count)
        XCTAssertNil(try read(fixture.tiff(garbage)).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m8(raw: 0x100))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m8(next: 8))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(note, noteLength: .max)).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(note, noteOffset: .max)).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(note, noteType: 1)).leicaLensType)
        XCTAssertEqual(try read(fixture.tiff(garbage, model: "Some lens")).lensModel, "Some lens")
    }

    func testRejectsM9SubdirectoriesOutsideTheirDeclaredRange() throws {
        let fixture = Fixture()
        let note = fixture.m9()
        // Valid child bytes are physically present in the TIFF in every case.
        XCTAssertNil(try read(fixture.tiff(note, noteLength: 26)).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m9(childLength: 17))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m9(childLength: .max))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m9(childOffset: .max))).leicaLensType)
        XCTAssertNil(try read(fixture.tiff(fixture.m9(childOffset: 8))).leicaLensType,
                     "The pointer must not loop back to the root IFD")
        XCTAssertNil(try read(fixture.tiff(fixture.m9(childType: 4))).leicaLensType)
    }

    func testMakerNoteFollowsTIFFByteOrder() throws {
        let le = Fixture()
        let be = Fixture(littleEndian: false)
        XCTAssertEqual(try read(be.tiff(be.m8())).leicaLensType?.raw, 122)
        XCTAssertEqual(try read(be.tiff(be.m9())).leicaLensType?.raw, 131)
        XCTAssertNil(try read(be.tiff(le.m8())).leicaLensType)
        XCTAssertNil(try read(le.tiff(be.m9())).leicaLensType)
        XCTAssertNil(try read(le.tiff(le.m8(raw: UInt32(122).byteSwapped))).leicaLensType)
        XCTAssertNil(try read(le.tiff(le.m9(childOffset: UInt32(26).byteSwapped))).leicaLensType)
    }

    func testScannerUsesMakerNoteOnlyWhenEXIFLensModelIsAbsent() throws {
        let fixture = Fixture()
        let knownName = "Noctilux-M 1:1.2/50 ASPH."
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let files = [
            "m8": fixture.tiff(fixture.m8()),
            "m9": fixture.tiff(fixture.m9()),
            "named": fixture.tiff(fixture.m9(), model: knownName),
            "unknown-name": fixture.tiff(fixture.m9(), model: "Unrecognized lens"),
            "m10": fixture.tiff(fixture.m8(version: 2, type: 1, count: 4), model: knownName),
        ]
        for (name, data) in files {
            try data.write(to: dir.appendingPathComponent(name).appendingPathExtension("dng"))
        }

        let outcome = DNGScanner.scan(folder: dir)
        XCTAssertEqual(outcome.unreadable, 0)
        XCTAssertEqual(outcome.files.count, files.count)
        let scanned = Dictionary(uniqueKeysWithValues: outcome.files.map { ($0.filename, $0) })
        XCTAssertEqual(scanned["m8.dng"]?.codeCandidates.map(\.code), ["011110"])
        XCTAssertEqual(scanned["m9.dng"]?.codeCandidates.map(\.code), ["100000"])
        let nameCode = try XCTUnwrap(SixBitTable.match(lensModel: knownName)?.code)
        XCTAssertNotEqual(nameCode, "100000")
        XCTAssertEqual(scanned["named.dng"]?.matchedCode?.code, nameCode)
        XCTAssertEqual(scanned["m10.dng"]?.matchedCode?.code, nameCode)
        XCTAssertEqual(scanned["unknown-name.dng"]?.codeCandidates, [])
    }

    private func read(_ data: Data) throws -> TIFFReader.LensMetadata {
        try TIFFReader(data: data).lensMetadata()
    }

    private struct Fixture {
        var littleEndian = true

        func m8(version: UInt8 = 0, type: UInt16 = 4, count: UInt32 = 1,
                raw: UInt32 = 122, next: UInt32 = 0) -> Data {
            let header = Data("LEICA".utf8) + Data([0, version, 0])
            return header + ifd([entry(0x0310, type, count, raw)], next: next)
        }

        func m9(childLength: UInt32 = 18, childOffset: UInt32 = 26,
                childType: UInt16 = 7, lensType: UInt16 = 4, raw: UInt32 = 131) -> Data {
            let header = Data("LEICA0".utf8) + Data([3, 0])
            let root = ifd([entry(0x3400, childType, childLength, childOffset)])
            let child = ifd([entry(0x3405, lensType, 1, raw)])
            return header + root + child
        }

        func tiff(_ note: Data, noteLength: UInt32? = nil, noteOffset: UInt32? = nil,
                  noteType: UInt16 = 7, model: String? = nil) -> Data {
            let lensModel = model.map { Data($0.utf8) + Data([0]) }
            let header = Data((littleEndian ? "II" : "MM").utf8) + bytes(UInt16(42)) + bytes(UInt32(8))
            let exifOffset = UInt32(header.count + 18) // IFD0 has one 12-byte entry
            let startOfNote = exifOffset + (lensModel == nil ? 18 : 30)
            var exif = [entry(0x927C, noteType, noteLength ?? UInt32(note.count), noteOffset ?? startOfNote)]
            if let lensModel {
                exif.append(entry(0xA434, 2, UInt32(lensModel.count), startOfNote + UInt32(note.count)))
            }
            return header + ifd([entry(0x8769, 4, 1, exifOffset)]) + ifd(exif) + note + (lensModel ?? Data())
        }

        private func entry(_ tag: UInt16, _ type: UInt16, _ count: UInt32, _ value: UInt32) -> Data {
            bytes(tag) + bytes(type) + bytes(count) + bytes(value)
        }

        private func ifd(_ entries: [Data], next: UInt32 = 0) -> Data {
            entries.reduce(into: bytes(UInt16(entries.count))) { $0 += $1 } + bytes(next)
        }

        private func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
            withUnsafeBytes(of: littleEndian ? value.littleEndian : value.bigEndian) { Data($0) }
        }
    }
}
