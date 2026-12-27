//  Blunderbook — analyse public Chess.com games on your own device.
//  Copyright (C) 2026 Serhii Omelchenko
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU General Public License as published by the Free Software Foundation, either version 3 of
//  the License, or (at your option) any later version. This program is distributed WITHOUT ANY
//  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
//  PURPOSE. See the GNU General Public License (LICENSE) for more details.

import SwiftUI

/// How wide the app's window actually is, never what kind of device it runs on, so a resized
/// iPad window and an unfolded iPhone Duo get the same treatment as a screen of that size.
enum LayoutTier: Equatable {
    /// Every iPhone, the folded Duo and narrow iPad windows: the layout as designed for phones.
    case compact
    /// iPad mini and 11" in portrait, the unfolded Duo in portrait, half-screen iPad windows.
    case regular
    /// iPad in landscape, 13" in portrait, the unfolded Duo in landscape.
    case wide

    init(width: CGFloat) {
        switch width {
        case ..<600: self = .compact
        case ..<900: self = .regular
        default: self = .wide
        }
    }
}

/// The space the window gives the app, measured once at the root.
struct ScreenSpace: Equatable {
    var size: CGSize = .zero

    var tier: LayoutTier { LayoutTier(width: size.width) }
    var isCompact: Bool { tier == .compact }
    /// Board on the left, everything else beside it: larger than a phone and wider than tall
    /// (iPad in landscape, the unfolded Duo on its side).
    var isSideBySide: Bool { !isCompact && size.width > size.height }

    /// The width a column of content gets beyond Compact, centred, so rows line up with the
    /// board instead of spanning the screen. Nil in Compact, where content runs full width.
    func columnWidth(max limit: CGFloat, margin: CGFloat = 100) -> CGFloat? {
        isCompact ? nil : min(limit, size.width - margin)
    }
}

extension Layout {
    /// The Game and drill on a large screen held upright: nearly the full width.
    static let largeColumn: CGFloat = 900
    /// The Games grid.
    static let gridColumn: CGFloat = 1200
    /// Sheets and forms beyond Compact.
    static let readableColumn: CGFloat = 600
    /// Between the board and the column beside it.
    static let sideBySideSpacing: CGFloat = 32
}

private struct ScreenSpaceKey: EnvironmentKey {
    static let defaultValue = ScreenSpace()
}

private struct LargeWindowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var screenSpace: ScreenSpace {
        get { self[ScreenSpaceKey.self] }
        set { self[ScreenSpaceKey.self] = newValue }
    }

    /// Whether the window is beyond Compact. A sheet measures its own, smaller `screenSpace`; this
    /// still tells it that it floats over a large screen instead of filling a phone's.
    var isLargeWindow: Bool {
        get { self[LargeWindowKey.self] }
        set { self[LargeWindowKey.self] = newValue }
    }
}

extension View {
    /// Measures the window, or a sheet, and hands its size to every screen below, and keeps the
    /// supported orientations in step with the screen the app is on (the Duo folds and unfolds).
    func measuresScreenSpace() -> some View {
        modifier(ScreenSpaceReader())
    }

    /// Development only: `-canvas 1180x820` lays the app out at that size and scales it to fit
    /// the window, to see a landscape or another screen's arrangement without turning the device.
    @ViewBuilder
    func debugCanvas() -> some View {
        #if DEBUG
        if let size = DebugCanvas.size {
            GeometryReader { proxy in
                let scale = min(1, min(proxy.size.width / size.width, proxy.size.height / size.height))
                self
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
            }
            .background(Color.black)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// For a sheet that holds a whole screen's worth, such as the Mistakes preview: on a large
    /// screen it takes a page's size instead of a form's. On a phone sheets are full height anyway.
    @ViewBuilder
    func pageSizedSheet() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }

    /// Caps the content at `width` and centres it, beyond Compact. In Compact it does nothing.
    func readableColumn(_ width: CGFloat, margin: CGFloat = 100, alignment: Alignment = .top) -> some View {
        modifier(ReadableColumn(limit: width, margin: margin, alignment: alignment))
    }
}

#if DEBUG
enum DebugCanvas {
    /// The size after `-canvas`, as `WIDTHxHEIGHT` in points.
    static let size: CGSize? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-canvas"), index + 1 < arguments.count else { return nil }
        let parts = arguments[index + 1].split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }()
}
#endif

private struct ScreenSpaceReader: ViewModifier {
    @State private var space = ScreenSpace()
    @Environment(\.isLargeWindow) private var isInLargeWindow

    func body(content: Content) -> some View {
        content
            .environment(\.screenSpace, space)
            .environment(\.isLargeWindow, isInLargeWindow || !space.isCompact)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                var size = size
                #if DEBUG
                // `-short-screen`: reports a screen as short as the folded Duo, to see its rows.
                if ProcessInfo.processInfo.arguments.contains("-short-screen") { size.height = min(size.height, 600) }
                #endif
                let changedShape = LayoutTier(width: size.width) != space.tier
                space.size = size
                if changedShape { Orientations.refresh() }
            }
    }
}

private struct ReadableColumn: ViewModifier {
    @Environment(\.screenSpace) private var space
    let limit: CGFloat
    let margin: CGFloat
    let alignment: Alignment

    func body(content: Content) -> some View {
        if let width = space.columnWidth(max: limit, margin: margin) {
            content
                .frame(maxWidth: width)
                .frame(maxWidth: .infinity, alignment: alignment)
        } else {
            content
        }
    }
}

/// Which way the app may turn. iPad turns every way (Info.plist). An iPhone stays upright,
/// except on a screen as large as a small tablet, which is the unfolded iPhone Duo.
enum Orientations {
    /// The shortest side, in points, from which an iPhone screen may rotate. The folded Duo is
    /// 466 wide; unfolded, 669.
    static let rotatingScreenSide: CGFloat = 600

    @MainActor
    static func supported(for window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        let bounds = window?.windowScene?.screen.bounds ?? .zero
        return min(bounds.width, bounds.height) >= rotatingScreenSide ? .allButUpsideDown : .portrait
    }

    /// Asks the system to read `supported(for:)` again, after the screen changed size.
    @MainActor
    static func refresh() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}
