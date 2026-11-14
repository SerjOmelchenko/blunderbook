//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import SwiftUI

/// The app's visual language, "Night Board": a ledger kept at night. A deep green-black ground,
/// warm paper-white ink, one amber accent, and two faces: Fraunces, a bookish serif, for titles
/// and the figures a screen leads with; the system face for everything you read or scan, with
/// tabular figures wherever a number changes in place.
///
/// Content sits directly on the ground — rows split by ruled hairlines rather than boxed in cards
/// — and Liquid Glass is reserved for the controls that float above it (see `Glass.swift`). The
/// design is dark by nature, so the app runs in dark appearance and every colour here is a single
/// value.
enum Palette {
    static func fixed(_ hex: UInt32) -> Color { Color(UIColor(hex: hex)) }

    // Surfaces: the board's own green, taken down to near-black.
    static let background = fixed(0x0B100E)
    static let surface = fixed(0x141A17)
    static let surfaceSunken = fixed(0x0F1412)
    static let surfaceRaised = fixed(0x1D2521)
    static let line = fixed(0x1F2723)
    static let hairline = fixed(0x2B342F)

    // Text: paper-white, never pure white.
    static let ink = fixed(0xF2EFE6)
    static let inkSecondary = fixed(0x9FA59C)
    static let inkTertiary = fixed(0x7D847C)

    // Accent. Text on an accent fill uses `onBrand`: amber is too light for white text.
    static let brand = fixed(0xF5B546)
    static let brandDeep = fixed(0xD9962A)
    static let brandSoft = fixed(0x2A2414)
    static let onBrand = fixed(0x1A1305)
    static let brass = fixed(0xE0A43A)
    static let brassSoft = fixed(0x2A2414)

    // Board
    static let boardLight = fixed(0xC8CBC4)
    static let boardDark = fixed(0x6B7A70)
    static let boardFrame = fixed(0x2B342F)
    static let boardHighlight = fixed(0xD9C27A)
    static let pieceLight = fixed(0xF4F0E6)
    static let pieceDark = fixed(0x1D211F)

    // Meaning — each also differs in lightness, and is always paired with text.
    static let win = fixed(0x7ED9A0)
    static let draw = fixed(0xAEB2AA)
    static let loss = fixed(0xFF8A7A)
    static let improved = fixed(0x7ED9A0)
    static let declined = fixed(0xFF6B5E)
    /// The three errors match their stars (`MoveStar`): gold, light red, red.
    static let inaccuracy = fixed(0xFFD60A)
    static let mistake = fixed(0xFF7B6B)
    static let blunder = fixed(0xFF453A)
    static let best = fixed(0x7ED9A0)
}

extension Severity {
    var color: Color {
        switch self {
        case .inaccuracy: return Palette.inaccuracy
        case .mistake: return Palette.mistake
        case .blunder: return Palette.blunder
        }
    }
}

extension EvalTrend {
    var color: Color {
        switch self {
        case .improved: return Palette.improved
        case .declined: return Palette.declined
        case .level: return Palette.draw
        }
    }
}

extension GameOutcome {
    var color: Color {
        switch self {
        case .win: return Palette.win
        case .draw: return Palette.draw
        case .loss: return Palette.loss
        case .unknown: return Palette.inkTertiary
        }
    }
}

/// Fraunces (SIL Open Font License), cut at two optical sizes: one drawn for large display
/// sizes, one for headings. Both SemiBold; the files are in `Resources/Fonts`.
enum Typeface {
    static let display = "FrauncesDisplay-SemiBold"
    static let title = "FrauncesTitle-SemiBold"

    /// From this size up, the display cut.
    static let displayFrom: CGFloat = 26

    static func name(for size: CGFloat) -> String { size >= displayFrom ? display : title }

    /// The size each text style has at the default text size.
    static func size(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }

    /// Titles in navigation bars take the display face too, scaled with the text size.
    @MainActor
    static func applyToNavigationBars() {
        let bar = UINavigationBar.appearance()
        if let large = UIFont(name: display, size: 34) {
            bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
        }
        if let inline = UIFont(name: title, size: 18) {
            bar.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
        }
    }
}

extension Font {
    /// The display face, scaled by Dynamic Type. Used for headings and any large figure.
    /// `weight` is kept for call sites; the face has one weight.
    static func display(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        let size = Typeface.size(for: style)
        return .custom(Typeface.name(for: size), size: size, relativeTo: style)
    }

    /// The display face at a size of its own, scaled with `style`.
    static func display(size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(Typeface.name(for: size), size: size, relativeTo: style)
    }

    /// The single oversized figure a screen leads with, such as the current rating.
    static var hero: Font { .custom(Typeface.display, fixedSize: 76) }

    static var eyebrow: Font { .system(.footnote).weight(.regular) }
    static var numeral: Font { .display(.title2) }
}

extension View {
    /// Quiet label above a section or figure. Sentence case: capitals read as shouting here.
    func eyebrowStyle() -> some View {
        font(.eyebrow)
            .foregroundStyle(Palette.inkSecondary)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

enum Layout {
    static let cardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 22
    static let gutter: CGFloat = 16
    /// Inset for content that sits directly on the ground, aligned with list rows.
    static let contentInset: CGFloat = 24
    static let tightGutter: CGFloat = 12
    /// Minimum tappable size (§11).
    static let minimumTarget: CGFloat = 44
}
