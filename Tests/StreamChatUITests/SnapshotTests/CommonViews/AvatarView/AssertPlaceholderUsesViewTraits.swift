//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import XCTest

@MainActor func AssertPlaceholderUsesViewTraits<View: UIView>(
    file: StaticString = #filePath,
    line: UInt = #line,
    makeView: (_ container: UIView) -> View,
    render: (View) -> UIImage?
) throws {
    func imageData(viewStyle: UIUserInterfaceStyle, currentStyle: UIUserInterfaceStyle) throws -> Data {
        let window = UIWindow()
        window.overrideUserInterfaceStyle = viewStyle
        let view = makeView(window)
        window.layoutIfNeeded()
        XCTAssertEqual(view.traitCollection.userInterfaceStyle, viewStyle, file: file, line: line)

        var image: UIImage?
        UITraitCollection(userInterfaceStyle: currentStyle).performAsCurrent {
            image = render(view)
        }
        return try XCTUnwrap(image?.pngData(), file: file, line: line)
    }

    let light = try imageData(viewStyle: .light, currentStyle: .light)
    let dark = try imageData(viewStyle: .dark, currentStyle: .dark)
    XCTAssertNotEqual(light, dark, file: file, line: line)
    XCTAssertEqual(try imageData(viewStyle: .light, currentStyle: .dark), light, file: file, line: line)
    XCTAssertEqual(try imageData(viewStyle: .dark, currentStyle: .light), dark, file: file, line: line)
}
