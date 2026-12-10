//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatAI
import SwiftUI
import XCTest

@MainActor
final class AIAppearance_Tests: XCTestCase {
    private var injected: AIAppearance!

    override func setUp() async throws {
        try await super.setUp()
        injected = InjectedValues[\.aiAppearance]
    }

    override func tearDown() async throws {
        InjectedValues[\.aiAppearance] = injected
        injected = nil
        try await super.tearDown()
    }

    func test_colors_deriveFromTheSharedTokens() {
        let tokens = DesignSystemTokens()
        tokens.colors.accentPrimary = .systemPurple
        tokens.colors.textSecondary = .systemTeal

        let appearance = AIAppearance(tokens: tokens)

        XCTAssertEqual(appearance.colors.toolCallAccent, .systemPurple)
        XCTAssertEqual(appearance.colors.composerSendButtonBackground, .systemPurple)
        XCTAssertEqual(appearance.colors.reasoningTitle, .systemTeal)
        XCTAssertEqual(appearance.colors.attachmentPickerOptionDescription, .systemTeal)
    }

    func test_replyColors_deriveFromTheSharedTokens() {
        let tokens = DesignSystemTokens()
        tokens.colors.textPrimary = .systemIndigo
        tokens.colors.textLink = .systemPurple
        tokens.colors.borderCoreDefault = .systemTeal

        let colors = AIAppearance(tokens: tokens).colors

        XCTAssertEqual(colors.assistantMessageText, .systemIndigo)
        XCTAssertEqual(colors.assistantMessageLink, .systemPurple)
        XCTAssertEqual(colors.assistantMessageTableBorder, .systemTeal)
    }

    func test_composerColors_deriveFromTheSharedTokens() {
        let tokens = DesignSystemTokens()
        tokens.colors.backgroundCoreElevation1 = .systemIndigo
        tokens.colors.borderCoreDefault = .systemTeal
        tokens.colors.textTertiary = .systemPink
        tokens.colors.textPrimary = .systemBrown
        tokens.colors.textOnAccent = .systemMint
        tokens.colors.backgroundCoreInverse = .systemOrange
        tokens.colors.textOnInverse = .systemYellow

        let colors = AIAppearance(tokens: tokens).colors

        XCTAssertEqual(colors.composerBackground, .systemIndigo)
        XCTAssertEqual(colors.composerAttachmentButtonBackground, .systemIndigo)
        XCTAssertEqual(colors.composerBorder, .systemTeal)
        XCTAssertEqual(colors.composerPlaceholder, .systemPink)
        XCTAssertEqual(colors.composerIcon, .systemBrown)
        XCTAssertEqual(colors.composerAttachmentButtonIcon, .systemBrown)
        XCTAssertEqual(colors.composerSendButtonIcon, .systemMint)
        XCTAssertEqual(colors.composerChatOptionBackground, .systemOrange)
        XCTAssertEqual(colors.composerChatOptionText, .systemYellow)
    }

    func test_colors_canBeOverriddenWithoutChangingTheTokens() {
        let appearance = AIAppearance()

        appearance.colors.reasoningRule = .systemPink

        XCTAssertEqual(appearance.colors.reasoningRule, .systemPink)
        XCTAssertNotEqual(appearance.tokens.colors.borderCoreDefault, .systemPink)
    }

    func test_appearancesWithTheSameTokens_shareThem() {
        let tokens = DesignSystemTokens()
        let chat = AIAppearance(tokens: tokens)
        let other = AIAppearance(tokens: tokens)

        tokens.layout.radiusXl = 20

        XCTAssertTrue(chat.tokens === other.tokens)
        XCTAssertEqual(other.tokens.layout.radiusXl, 20)
    }

    func test_injectedAppearance_isTheSharedOneByDefault() {
        XCTAssertTrue(InjectedValues[\.aiAppearance] === AIAppearance.shared)
    }

    func test_injectedAppearance_whenReplaced_isWhatViewsRead() {
        let appearance = AIAppearance()
        appearance.colors.toolCallSuccess = .systemMint

        InjectedValues[\.aiAppearance] = appearance

        XCTAssertTrue(InjectedValues[\.aiAppearance.colors] === appearance.colors)
        XCTAssertEqual(InjectedValues[\.aiAppearance.colors].toolCallSuccess, .systemMint)
        XCTAssertTrue(InjectedValues[\.aiAppearance.fonts] === appearance.fonts)
        XCTAssertTrue(InjectedValues[\.aiAppearance.tokens.fonts] === appearance.tokens.fonts)
    }

    func test_fonts_deriveFromTheSharedTokens() {
        let tokens = DesignSystemTokens()
        tokens.fonts.subheadline = .title
        tokens.fonts.headline = .largeTitle

        let appearance = AIAppearance(tokens: tokens)

        XCTAssertEqual(appearance.fonts.messagePart, .title)
        XCTAssertEqual(appearance.fonts.suggestion, .title)
        XCTAssertEqual(appearance.fonts.chatOptionTitle, .largeTitle)
    }

    func test_smallFonts_deriveFromTheSharedTokens() {
        let tokens = DesignSystemTokens()
        tokens.fonts.caption1 = .footnote
        tokens.fonts.title2 = .title
        tokens.layout.iconSizeXs = 14

        let fonts = AIAppearance(tokens: tokens).fonts

        XCTAssertEqual(fonts.codeBlockLanguage, Font.footnote.monospaced())
        XCTAssertEqual(fonts.chartAnnotation, .footnote)
        XCTAssertEqual(fonts.reasoningFootnote, .footnote)
        XCTAssertEqual(fonts.reasoningDisclosure, Font.footnote.weight(.semibold))
        XCTAssertEqual(fonts.attachmentPickerTileFailureIcon, Font.title.weight(.semibold))
        XCTAssertEqual(fonts.attachmentBadgeIcon, Font.system(size: 14, weight: .bold))
    }

    func test_codeColors_haveLightAndDarkVariants() {
        let colors = AIAppearance().colors
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)

        for color in [colors.codeKeyword, colors.codeString, colors.codeType, colors.codeComment] {
            XCTAssertNotEqual(color.resolvedColor(with: light), color.resolvedColor(with: dark))
        }
    }

    func test_voiceVisualization_isTheAccentUntilChanged() {
        let tokens = DesignSystemTokens()
        tokens.colors.accentPrimary = .systemPurple
        let colors = AIAppearance(tokens: tokens).colors

        XCTAssertEqual(colors.voiceVisualization, [.systemPurple])

        colors.voiceVisualization = [.systemPink, .systemOrange]
        XCTAssertEqual(colors.voiceVisualizationPalette, [.systemPink, .systemOrange])

        colors.voiceVisualization = []
        XCTAssertEqual(colors.voiceVisualizationPalette, [.systemPurple])
    }
}
