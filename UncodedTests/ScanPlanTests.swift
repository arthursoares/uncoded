import XCTest
@testable import Uncoded

final class ScanPlanTests: XCTestCase {
    @MainActor
    func testSelectedUnresolvedPhotoDoesNotFallBackToOtherPendingWrites() {
        let session = ScanSession()
        let unresolved = frame("unresolved")
        let pending = frame("pending")
        let lens = UserLens(name: "35mm lens", make: "Example")
        session.results = [unresolved, pending]
        session.assign(lens, to: [pending.url])
        session.select([unresolved.url])
        let plan = ScanView.ScanPlan(session: session, mappings: [], lenses: [lens])

        XCTAssertTrue(plan.primaryTargets(selection: session.selection, failuresOnly: false).isEmpty,
                      "The selected action must stay disabled, not fix the other photo")
        XCTAssertEqual(plan.primaryTargets(selection: [], failuresOnly: false).map(\.file.url),
                       [pending.url], "The other photo is available through explicit Fix All")
    }

    @MainActor
    func testAssignmentKeepsTheNextFixLimitedToTheSelectedPhotos() {
        let session = ScanSession()
        let selected = frame("selected")
        let other = frame("other")
        let lens = UserLens(name: "35mm lens", make: "Example")
        session.results = [selected, other]
        session.assign(lens, to: [other.url])
        session.select([selected.url])
        session.assign(lens, to: session.selection)
        let plan = ScanView.ScanPlan(session: session, mappings: [], lenses: [lens])

        XCTAssertEqual(plan.primaryTargets(selection: session.selection, failuresOnly: false).map(\.file.url),
                       [selected.url])
        XCTAssertEqual(plan.primaryTargets(selection: [], failuresOnly: false).count, 2)
    }

    @MainActor
    func testFailuresFilterExcludesHiddenPendingPhotosFromSelectionScope() {
        let session = ScanSession()
        let failed = frame("failed")
        let pending = frame("pending")
        let lens = UserLens(name: "35mm lens", make: "Example")
        session.results = [failed, pending]
        session.assign(lens, to: [failed.url, pending.url])
        session.fixState[failed.url] = .failed("Temporary write failure")
        let plan = ScanView.ScanPlan(session: session, mappings: [], lenses: [lens])

        XCTAssertEqual(plan.primaryTargets(selection: [], failuresOnly: true).map(\.file.url), [failed.url])
        XCTAssertTrue(plan.primaryTargets(selection: [pending.url], failuresOnly: true).isEmpty)
    }

    @MainActor
    func testXMPClaimOutranksMakerNoteMappingButNotManualOverride() {
        let session = ScanSession()
        let actual = UserLens(name: "Actual lens", make: "Example")
        let mapped = UserLens(name: "Mapped lens", make: "Example")
        let mapping = CodeMapping(code: "100000", leicaLensName: "Summilux-M", lens: mapped)
        let claimed = makerNoteFrame("claimed", raw: 131, xmp: " actual lens ")
        let unmatched = makerNoteFrame("unmatched", raw: 131, xmp: "Unrecognized lens")
        session.results = [claimed, unmatched]

        let plan = ScanView.ScanPlan(session: session, mappings: [mapping], lenses: [actual, mapped])
        XCTAssertEqual(claimed.matchedCode?.code, "100000")
        XCTAssertTrue(plan.resolution(for: claimed).lens === actual)
        XCTAssertTrue(plan.resolution(for: claimed).isClaimed)
        XCTAssertTrue(plan.targetByURL[claimed.url]?.lens === actual)
        XCTAssertTrue(plan.targetByURL[unmatched.url]?.lens === mapped)

        session.assign(mapped, to: [claimed.url])
        let manualPlan = ScanView.ScanPlan(session: session, mappings: [mapping], lenses: [actual, mapped])
        XCTAssertTrue(manualPlan.resolution(for: claimed).isManual)
        XCTAssertTrue(manualPlan.targetByURL[claimed.url]?.lens === mapped)
    }

    @MainActor
    func testEXIFCodeMappingKeepsPrecedenceOverXMPAndMakerNote() throws {
        let session = ScanSession()
        let xmpLens = UserLens(name: "Actual lens", make: "Example")
        let mapped = UserLens(name: "Mapped lens", make: "Example")
        let file = makerNoteFrame("exif", raw: 156, xmp: xmpLens.name,
                                  exif: "Noctilux-M 1:1.2/50 ASPH.")
        let code = try XCTUnwrap(file.matchedCode?.code)
        XCTAssertNotEqual(code, "100111")
        let mapping = CodeMapping(code: code, leicaLensName: "Noctilux-M", lens: mapped)
        session.results = [file]

        let plan = ScanView.ScanPlan(session: session, mappings: [mapping], lenses: [xmpLens, mapped])
        XCTAssertFalse(file.requiresManualAssignmentForFix)
        XCTAssertTrue(plan.targetByURL[file.url]?.lens === mapped)
    }

    @MainActor
    func testM9MenuSelectionDisplaysCodeButRequiresManualAssignment() {
        let session = ScanSession()
        let actual = UserLens(name: "Actual lens", make: "Example")
        let mapped = UserLens(name: "Mapped lens", make: "Example")
        let mapping = CodeMapping(code: "100111", leicaLensName: "Macro-Elmar-M", lens: mapped)
        let menu = makerNoteFrame("menu", raw: 156)
        let menuWithXMP = makerNoteFrame("menu-claimed", raw: 156, xmp: actual.name)
        let coded = makerNoteFrame("coded", raw: 157)
        session.results = [menu, menuWithXMP, coded]

        let plan = ScanView.ScanPlan(session: session, mappings: [mapping], lenses: [actual, mapped])
        XCTAssertEqual(menu.matchedCode?.code, "100111")
        XCTAssertEqual(coded.matchedCode?.code, "100111")
        XCTAssertTrue(menu.requiresManualAssignmentForFix)
        XCTAssertFalse(coded.requiresManualAssignmentForFix)
        XCTAssertNil(plan.resolution(for: menu).lens)
        XCTAssertTrue(plan.resolution(for: menuWithXMP).lens === actual)
        XCTAssertEqual(plan.targets.map(\.file.url), [coded.url])
        XCTAssertTrue(plan.targetByURL[coded.url]?.lens === mapped)
        XCTAssertTrue(plan.unclaimedCodes.isEmpty)

        let noMapping = ScanView.ScanPlan(session: session, mappings: [], lenses: [actual, mapped])
        XCTAssertEqual(noMapping.unclaimedCodes[["100111"]]?.frames, [coded.url])

        session.assign(actual, to: [menu.url, menuWithXMP.url])
        let manualPlan = ScanView.ScanPlan(session: session, mappings: [mapping], lenses: [actual, mapped])
        XCTAssertTrue(manualPlan.resolution(for: menu).isManual)
        XCTAssertTrue(manualPlan.targetByURL[menu.url]?.lens === actual)
        XCTAssertTrue(manualPlan.targetByURL[menuWithXMP.url]?.lens === actual)
    }

    private func makerNoteFrame(_ name: String, raw: UInt32, xmp: String? = nil, exif: String? = nil) -> ScannedDNG {
        var metadata = TIFFReader.LensMetadata()
        metadata.leicaLensType = .init(raw: raw, layout: .leica4)
        metadata.auxLens = xmp
        metadata.lensModel = exif
        return ScannedDNG(url: URL(fileURLWithPath: "/scan-plan/\(name).dng"), meta: metadata)
    }

    private func frame(_ name: String) -> ScannedDNG {
        ScannedDNG(url: URL(fileURLWithPath: "/scan-plan/\(name).dng"),
                   meta: TIFFReader.LensMetadata(), codeCandidates: [])
    }
}
