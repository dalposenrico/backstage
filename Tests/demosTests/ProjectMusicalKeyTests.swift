import XCTest
@testable import demos

final class ProjectMusicalKeyTests: XCTestCase {
    func testParsesSeparatedKeyComponents() {
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "F♯ minor"),
            ProjectMusicalKeySelection(note: "F", accidental: .sharp, mode: .minor)
        )
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "B♭ major"),
            ProjectMusicalKeySelection(note: "B", accidental: .flat, mode: .major)
        )
    }

    func testMigratesLegacyEnharmonicDisplayToFirstSpelling() {
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "C♯/D♭ major"),
            ProjectMusicalKeySelection(note: "C", accidental: .sharp, mode: .major)
        )
    }

    func testParsesExtendedAbletonScaleModes() {
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "E Phrygian Dominant")?.mode,
            .phrygianDominant
        )
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "C♯ Half-whole Diminished")?.mode,
            .halfWholeDiminished
        )
        XCTAssertEqual(
            ProjectMusicalKeys.selection(from: "B♭ Messiaen 7")?.mode,
            .messiaenSeven
        )
    }

    func testEveryModeRoundTripsThroughDisplayName() {
        for mode in ProjectKeyMode.allCases {
            let selection = ProjectMusicalKeySelection(note: "F", accidental: .sharp, mode: mode)
            XCTAssertEqual(ProjectMusicalKeys.selection(from: selection.displayName), selection)
        }
    }

    func testRejectsMissingOrUnrecognizedKeys() {
        XCTAssertNil(ProjectMusicalKeys.selection(from: nil))
        XCTAssertNil(ProjectMusicalKeys.selection(from: "12A"))
    }

    func testReadsScaleOnlyWhenScaleModeIsOn() {
        let scaleOffXML = """
        <Ableton>
            <LiveSet>
                <Tracks>
                    <MidiTrack>
                        <MidiClip>
                            <IsInKey Value="true" />
                            <ScaleInformation>
                                <Root Value="7" />
                                <Name Value="1" />
                            </ScaleInformation>
                        </MidiClip>
                    </MidiTrack>
                </Tracks>
                <Grid>
                    <Fixed Value="true" />
                </Grid>
                <ScaleInformation>
                    <Root Value="0" />
                    <Name Value="0" />
                </ScaleInformation>
                <InKey Value="false" />
                <SmpteFormat Value="0" />
            </LiveSet>
        </Ableton>
        """
        XCTAssertNil(AbletonProjectInspector.readScale(in: scaleOffXML))

        let scaleMissingInKeyXML = """
        <Ableton>
            <LiveSet>
                <Grid><Fixed Value="true" /></Grid>
                <ScaleInformation>
                    <RootNote Value="0" />
                    <Name Value="Major" />
                </ScaleInformation>
                <SmpteFormat Value="0" />
            </LiveSet>
        </Ableton>
        """
        XCTAssertNil(AbletonProjectInspector.readScale(in: scaleMissingInKeyXML))

        let gMinorOnXML = """
        <Ableton>
            <LiveSet>
                <Tracks>
                    <MidiTrack>
                        <MidiClip>
                            <IsInKey Value="false" />
                            <ScaleInformation>
                                <Root Value="0" />
                                <Name Value="0" />
                            </ScaleInformation>
                        </MidiClip>
                    </MidiTrack>
                </Tracks>
                <Grid><Fixed Value="true" /></Grid>
                <ScaleInformation>
                    <Root Value="7" />
                    <Name Value="1" />
                </ScaleInformation>
                <InKey Value="true" />
                <SmpteFormat Value="0" />
            </LiveSet>
        </Ableton>
        """
        XCTAssertEqual(AbletonProjectInspector.readScale(in: gMinorOnXML), "G Minor")

        let aPhrygianOnXML = """
        <Ableton>
            <LiveSet>
                <Grid><Fixed Value="true" /></Grid>
                <ScaleInformation>
                    <Root Value="9" />
                    <Name Value="5" />
                </ScaleInformation>
                <InKey Value="true" />
                <SmpteFormat Value="0" />
            </LiveSet>
        </Ableton>
        """
        XCTAssertEqual(AbletonProjectInspector.readScale(in: aPhrygianOnXML), "A Phrygian")

        let cMajorExplicitOnXML = """
        <Ableton>
            <LiveSet>
                <Grid><Fixed Value="true" /></Grid>
                <ScaleInformation>
                    <Root Value="0" />
                    <Name Value="0" />
                </ScaleInformation>
                <InKey Value="true" />
                <SmpteFormat Value="0" />
            </LiveSet>
        </Ableton>
        """
        XCTAssertEqual(AbletonProjectInspector.readScale(in: cMajorExplicitOnXML), "C Major")
    }

    func testProjectDisplayKeyShowsDashWhenKeyIsNil() {
        let project = Project(
            name: "No Scale",
            folderURL: URL(fileURLWithPath: "/tmp/No Scale", isDirectory: true),
            tracks: [],
            versions: [],
            creationDate: .distantPast,
            tags: [],
            bpm: nil,
            plugins: [],
            activity: ProjectActivity(),
            latestModification: .distantPast,
            key: nil
        )
        XCTAssertEqual(project.displayKey, "—")
    }
}
