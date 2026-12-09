import Testing
@testable import AITrafficLightCore

@MainActor
struct DetailInteractionTests {
    @Test func enteringThePanelCancelsThePendingExit() async throws {
        let interaction = DetailInteraction(openDelay: .zero, closeDelay: .milliseconds(30))
        interaction.hover(.tasks(.red), inside: true)
        try await waitFor(.preview(.tasks(.red)), in: interaction)
        interaction.hover(.tasks(.red), inside: false)
        interaction.hoverPanel(for: .tasks(.red), inside: true)
        try await Task.sleep(for: .milliseconds(70))
        #expect(interaction.presentation == .preview(.tasks(.red)))
        interaction.hoverPanel(for: .tasks(.green), inside: false)
        try await waitFor(nil, in: interaction)
    }

    @Test func clickPromotesPreviewAndSuppressesReopeningUntilReentry() async throws {
        let interaction = DetailInteraction(openDelay: .zero, closeDelay: .zero)
        interaction.hover(.quota, inside: true)
        try await waitFor(.preview(.quota), in: interaction)
        interaction.click(.quota)
        interaction.hover(.quota, inside: false)
        interaction.hover(.tasks(.yellow), inside: true)
        #expect(interaction.presentation == .pinned(.quota))
        interaction.hover(.quota, inside: true)
        interaction.click(.quota)
        interaction.hover(.quota, inside: true)
        #expect(interaction.presentation == nil)
        interaction.hover(.quota, inside: false)
        interaction.hover(.quota, inside: true)
        try await waitFor(.preview(.quota), in: interaction)
    }

    @Test func staleExitsAndCancelledPreviewsCannotReplaceAClick() async throws {
        let interaction = DetailInteraction(openDelay: .milliseconds(30), closeDelay: .zero)
        interaction.hover(.tasks(.red), inside: true)
        interaction.hover(.tasks(.yellow), inside: true)
        interaction.hover(.tasks(.red), inside: false)
        try await waitFor(.preview(.tasks(.yellow)), in: interaction)
        interaction.hover(.quota, inside: true)
        interaction.click(.tasks(.green))
        try await Task.sleep(for: .milliseconds(70))
        #expect(interaction.presentation == .pinned(.tasks(.green)))
        interaction.dismiss()
        interaction.hoverPanel(for: .tasks(.green), inside: false)
        #expect(interaction.presentation == nil)
    }

    @Test func taskHousingDefersToEachLightAndRestoresAllOnExit() async throws {
        let interaction = DetailInteraction(openDelay: .zero, closeDelay: .zero)
        interaction.hoverTaskHousing(.all)
        try await waitFor(.preview(.tasks(.all)), in: interaction)
        for filter in [DrawerFilter.red, .yellow, .green] {
            interaction.hoverTaskHousing(filter)
            try await waitFor(.preview(.tasks(filter)), in: interaction)
            interaction.hoverTaskHousing(.all)
            try await waitFor(.preview(.tasks(.all)), in: interaction)
        }
        interaction.hoverPanel(for: .tasks(.all), inside: true)
        interaction.hoverTaskHousing(nil)
        interaction.hoverPanel(for: .tasks(.all), inside: false)
        try await waitFor(nil, in: interaction)
    }

    @Test func cameraCutoutOwnsInvisibleWingPaddingAndHonorsPinning() async throws {
        let interaction = DetailInteraction(openDelay: .zero, closeDelay: .zero)
        interaction.hover(.quota, inside: true)
        try await waitFor(.preview(.quota), in: interaction)
        interaction.hoverNotchGap(inside: true)
        try await waitFor(.preview(.tasks(.all)), in: interaction)
        interaction.hover(.quota, inside: false)
        interaction.hoverTaskHousing(.all)
        interaction.hoverNotchGap(inside: false)
        #expect(interaction.presentation == .preview(.tasks(.all)))
        interaction.hoverTaskHousing(nil)
        interaction.hover(.quota, inside: true)
        try await waitFor(.preview(.quota), in: interaction)
        interaction.click(.quota)
        interaction.hoverNotchGap(inside: true)
        interaction.hover(.quota, inside: false)
        #expect(interaction.presentation == .pinned(.quota))
        interaction.dismiss()
        interaction.hoverNotchGap(inside: true)
        #expect(interaction.presentation == nil)
        interaction.hoverNotchGap(inside: false)
        interaction.hoverNotchGap(inside: true)
        try await waitFor(.preview(.tasks(.all)), in: interaction)
    }

    private func waitFor(_ state: DetailInteraction.Presentation?, in interaction: DetailInteraction) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while interaction.presentation != state && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(interaction.presentation == state)
    }
}
