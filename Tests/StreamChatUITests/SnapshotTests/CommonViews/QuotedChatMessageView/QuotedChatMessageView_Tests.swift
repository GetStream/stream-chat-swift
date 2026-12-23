//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
@testable import StreamChatUI
import StreamSwiftTestHelpers
import SwiftUI
import XCTest

@MainActor final class QuotedChatMessageView_Tests: XCTestCase {
    private var view: QuotedChatMessageView!

    // MARK: - Lifecycle

    override func setUp() {
        super.setUp()
        view = QuotedChatMessageView().withoutAutoresizingMaskConstraints
        view.addSizeConstraints()
        view.components = .mock
        view.backgroundColor = .gray
    }

    override func tearDown() {
        super.tearDown()
        view = nil
    }

    // MARK: - appearance

    func test_emptyAppearance() {
        view.content = makeContent(text: "")

        AssertSnapshot(view, variants: .onlyUserInterfaceStyles)
    }

    func test_defaultAppearance() {
        view.content = makeContent(text: "Hello Vader!")

        AssertSnapshot(view)
    }
    
    func test_withDeletedMessage() {
        let message = ChatMessage.mock(
            id: .unique,
            cid: .unique,
            text: "Hello Vader!",
            author: .mock(id: .unique),
            deletedAt: .unique,
            isSentByCurrentUser: true
        )
        view.content = QuotedChatMessageView.Content(message: message, avatarAlignment: .leading)
        AssertSnapshot(view)
    }

    func test_withImageAttachmentAppearance() {
        let attachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )
        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)

        view.content = makeContent(text: "", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view, suffix: "-emptyText")
    }
    
    func test_withImageAttachmentAppearance_currentUser() {
        let attachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )
        view.content = makeContent(
            text: "Hello Vader!",
            isSentByCurrentUser: true,
            avatarAlignment: .trailing,
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view)

        view.content = makeContent(
            text: "",
            isSentByCurrentUser: true,
            avatarAlignment: .trailing,
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view, suffix: "-emptyText")
    }

    func test_withFileAttachmentAppearance() {
        let attachment = ChatMessageFileAttachment.mock(
            id: .unique,
            title: "Data.csv",
            assetURL: .unique(),
            file: AttachmentFile(type: .csv, size: 0, mimeType: "text/csv"),
            localState: nil
        )

        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)

        view.content = makeContent(text: "", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view, suffix: "-emptyText")
    }
    
    func test_withFileAttachmentAppearance_currentUser() {
        let attachment = ChatMessageFileAttachment.mock(
            id: .unique,
            title: "Data.csv",
            assetURL: .unique(),
            file: AttachmentFile(type: .csv, size: 0, mimeType: "text/csv"),
            localState: nil
        )

        view.content = makeContent(
            text: "Hello Vader!",
            isSentByCurrentUser: true,
            avatarAlignment: .trailing,
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view)

        view.content = makeContent(
            text: "",
            isSentByCurrentUser: true,
            avatarAlignment: .trailing,
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view, suffix: "-emptyText")
    }

    func test_withAudioAttachmentAppearance() {
        let attachment = ChatMessageAudioAttachment.mock(id: .unique)

        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)

        view.content = makeContent(text: "", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view, suffix: "-emptyText")
    }

    func test_withLinkAttachmentAppearance() {
        let attachment = ChatMessageLinkAttachment.mock(
            id: .unique,
            originalURL: URL(string: "https://www.yoda.com")!,
            assetURL: .unique(),
            previewURL: TestImages.yoda.url
        )

        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)
    }
    
    func test_withLinkAttachmentAppearance_currentUser() {
        let attachment = ChatMessageLinkAttachment.mock(
            id: .unique,
            originalURL: URL(string: "https://www.yoda.com")!,
            assetURL: .unique(),
            previewURL: TestImages.yoda.url
        )

        view.content = makeContent(
            text: "Hello Vader!",
            isSentByCurrentUser: true,
            avatarAlignment: .trailing,
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view)
    }

    func test_withGiphyAttachmentAppearance() {
        let attachment = ChatMessageGiphyAttachment(
            id: .unique,
            type: .giphy,
            payload: .init(title: "", previewURL: TestImages.yoda.url, actions: []),
            downloadingState: nil,
            uploadingState: nil
        )

        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)

        view.content = makeContent(text: "", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view, suffix: "-emptyText")
    }

    func test_withVoiceRecordingAttachmentAppearance() {
        let attachment = ChatMessageVoiceRecordingAttachment.mock(
            id: .unique,
            duration: 59
        )

        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)
    }

    func test_withVoiceRecordingAndImageAttachmentAppearance() {
        let voiceRecording = ChatMessageVoiceRecordingAttachment.mock(
            id: .unique,
            duration: 59
        )
        let image = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )
        let attachments = [image.asAnyAttachment, voiceRecording.asAnyAttachment]

        view.content = makeContent(text: "", attachments: attachments)

        AssertSnapshot(view)

        view.content = makeContent(
            text: "Hello Darth Vader! Where is my light saber?",
            attachments: attachments
        )

        AssertSnapshot(view, suffix: "-longText")
    }

    func test_withLongTextAppearance() {
        let attachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )
        view.content = makeContent(text: "Hello Darth Vader! Where is my light saber?", attachments: [attachment.asAnyAttachment])

        AssertSnapshot(view)
    }

    func test_withTranslatedText() {
        view.content = makeContent(
            text: "Hello!",
            translations: [.portuguese: "Olá"],
            channel: .mock(cid: .unique, membership: .mock(id: .unique, language: .portuguese))
        )

        AssertSnapshot(view, variants: [.defaultLight])
    }

    func test_withTranslatedText_whenHasAttachments() {
        let attachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )

        view.content = makeContent(
            text: "Hello!",
            translations: [.portuguese: "Olá"],
            channel: .mock(cid: .unique, membership: .mock(id: .unique, language: .portuguese)),
            attachments: [attachment.asAnyAttachment]
        )

        AssertSnapshot(view, variants: [.defaultLight])
    }

    func test_withAvatarAlignmentRightAppearance() {
        view.content = makeContent(text: "Hello Vader!", avatarAlignment: .trailing)

        AssertSnapshot(view)
    }

    // Snapshots do not render masked corners.
    func test_setAvatarAlignment_squareCornerIsNextToTheAvatar() {
        let bottomLeft = CACornerMask.layerMinXMaxYCorner
        let bottomRight = CACornerMask.layerMaxXMaxYCorner
        let expectedSquareCorners: [(UISemanticContentAttribute, QuotedAvatarAlignment, CACornerMask)] = [
            (.forceLeftToRight, .leading, bottomLeft),
            (.forceLeftToRight, .trailing, bottomRight),
            (.forceRightToLeft, .leading, bottomRight),
            (.forceRightToLeft, .trailing, bottomLeft)
        ]

        for (direction, alignment, squareCorner) in expectedSquareCorners {
            view.containerView.semanticContentAttribute = direction
            view.setAvatarAlignment(alignment)

            XCTAssertEqual(
                view.contentContainerView.layer.maskedCorners,
                CACornerMask.all.subtracting(squareCorner),
                "direction: \(direction.rawValue), alignment: \(alignment.rawValue)"
            )
        }
    }

    func test_withAvatarAlignmentLeftAppearance() {
        view.content = makeContent(text: "Hello Vader!", avatarAlignment: .leading)

        AssertSnapshot(view)
    }

    func test_withUnsupportedAttachment() {
        view.content = makeContent(text: "Hello!", attachments: [.dummy(type: "location")])

        AssertSnapshot(view)
    }

    func test_withUnsupportedAttachment_whenEmptyText() {
        view.content = makeContent(text: "", attachments: [.dummy(type: "location")])

        AssertSnapshot(view, variants: [.defaultLight])
    }

    func test_withPoll() {
        view.content = makeContent(text: "", poll: .mock(name: "Best player"))

        AssertSnapshot(view, variants: [.defaultLight])
    }

    func test_appearanceCustomization_usingComponents() {
        class TestView: ChatAvatarView {
            override func setUpAppearance() {
                super.setUpAppearance()

                imageView.layer.shadowColor = UIColor.black.cgColor
                imageView.layer.shadowOpacity = 1
                imageView.layer.shadowOffset = .zero
                imageView.layer.shadowRadius = 5
                imageView.clipsToBounds = false
            }
        }

        var components = Components()
        components.avatarView = TestView.self

        view.content = makeContent(text: "Hello Vader!")
        view.components = components

        AssertSnapshot(view, variants: [.defaultLight])
    }

    func test_appearanceCustomization_usingSubclassing() {
        class TestView: QuotedChatMessageView {
            override func setUpAppearance() {
                super.setUpAppearance()

                contentContainerView.layer.borderColor = UIColor.yellow.cgColor
                contentContainerView.backgroundColor = .lightGray
            }

            override func setUpLayout() {
                super.setUpLayout()

                containerView.alignment = .center

                attachmentPreviewView.widthAnchor.constraint(equalToConstant: 50).isActive = true
                attachmentPreviewView.heightAnchor.constraint(equalToConstant: 50).isActive = true
                attachmentPreviewView.layer.cornerRadius = 50 / 4

                authorAvatarView.widthAnchor.constraint(equalToConstant: 28).isActive = true
                authorAvatarView.heightAnchor.constraint(equalToConstant: 28).isActive = true
            }
        }

        let view = TestView().withoutAutoresizingMaskConstraints
        let attachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url,
            title: ""
        )
        view.content = makeContent(text: "Hello Vader!", attachments: [attachment.asAnyAttachment])
        view.addSizeConstraints()
        view.components = .mock

        AssertSnapshot(view, variants: [.defaultLight])
    }
}

private extension QuotedChatMessageView {
    func addSizeConstraints() {
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 360)
        ])
    }
}

// MARK: - Factory Helper

extension QuotedChatMessageView_Tests {
    func makeContent(
        text: String,
        translations: [TranslationLanguage: String]? = nil,
        channel: ChatChannel? = nil,
        isSentByCurrentUser: Bool = false,
        avatarAlignment: QuotedAvatarAlignment = .leading,
        attachments: [AnyChatMessageAttachment] = [],
        poll: Poll? = nil
    ) -> QuotedChatMessageView.Content {
        let message = ChatMessage.mock(
            id: .unique,
            cid: .unique,
            text: text,
            author: .mock(id: .unique),
            translations: translations,
            attachments: attachments,
            isSentByCurrentUser: isSentByCurrentUser,
            poll: poll
        )
        return .init(message: message, avatarAlignment: avatarAlignment, channel: channel)
    }
}
