# iPhone Duo Display & UI Adaptation Specifications

Comprehensive hardware specifications, `safeAreaInsets` geometry, and iOS 27.1 UI adaptation guidelines for earning the **"Made for iPhone Duo"** App Store badge.

---

## 1. Display & Physical Hardware Specifications

The **iPhone Duo** features two Super Retina XDR LTPO OLED displays sharing a consistent **~1.42–1.45:1 aspect ratio**, allowing interfaces to scale smoothly from a compact smartphone into a mini-tablet workspace.

### Comparison Table: Folded vs. Unfolded

| Attribute | Folded (Outer Cover Display) | Unfolded (Inner Folding Display) |
| :--- | :--- | :--- |
| **Screen Size (Diagonal)** | 5.4 in (5.36 in standard rectangle) | 7.6 in (7.58 in standard rectangle) |
| **Physical Resolution** | 1398 × 2034 pixels | 1878 × 2670 pixels |
| **Logical Points (@3x)** | 466 × 678 pt | 669 × 951 pt (2007 × 2853 rendered) |
| **Pixel Density** | 460 ppi | 430 ppi |
| **Aspect Ratio** | ~1.45:1 | ~1.42:1 |
| **Surface & Protection** | Ceramic Shield 2 + Anti-reflective | Nano-texture matte finish + Wide-angle OLED |
| **Front Camera** | 12MP Center Stage hole-punch | Under-display FaceTime camera |
| **Device Dimensions (H × W × D)** | 4.64 × 3.31 × 0.44 in (117.8 × 84.1 × 11.3 mm) | 4.64 × 6.48 × 0.21 in (117.8 × 164.6 × 5.2 mm) |
| **Primary Dock Placement** | Vertical strip along right edge | Right outer edge (or left outer edge in Split View) |

### Shared Display Capabilities
* **Refresh Rate:** Adaptive ProMotion (1Hz–120Hz) with Always-On display support
* **Brightness:** 1,000 nits max typical, 1,600 nits HDR peak, 3,000 nits outdoor peak, 1 nit minimum
* **Color & Contrast:** 2,000,000:1 contrast ratio, Wide Color (P3), True Tone, HDR, Haptic Touch
* **Stylus Support:** Apple Pencil (USB-C) supported on both inner and outer displays

---

## 2. Dock & System Chrome Layout Architecture

Because the folded iPhone Duo is shorter and wider than a traditional iPhone, **iOS 27 relocates system chrome to the vertical side edges** to preserve vertical content height:

* **Right-Edge Vertical Strip (Folded & Single-App Unfolded):** The **Dock**, vertically oriented **Dynamic Island**, and circular **status indicator** sit in an **84 pt** column along the trailing (right) edge. Native navigation bars and tab bars automatically dock into this vertical rail.
* **Split View Dual-Edge Layout (Unfolded):** When two apps run side-by-side in Split View, system and app controls move to the outer edges away from the center hinge:
  * **Left App Pane:** Absorbs controls and Dock access along the **left outer edge**.
  * **Right App Pane:** Retains controls and Dock access along the **right outer edge**.
* **Legacy App Behavior:** Apps compiled against pre-iOS 27 SDKs render a black pillarbox bar along the right-hand control column on the outer screen and run in a letterboxed viewport on the inner screen.

---

## 3. SwiftUI & UIKit `safeAreaInsets` Behavior

Compiling against **Xcode 27.1 (iOS 27.1 SDK)** unlocks full edge-to-edge rendering and automatic vertical bar adaptation.

### Exact Inset Values by Display State (iOS 27.1+)

| Device State | Top Inset | Leading (Left) Inset | Trailing (Right) Inset | Bottom Inset | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Outer Display (Trailing Bar)** | `0 pt` | `0 pt` | `84 pt` | `34 pt` | Upper-right `84 × 120 pt` status/camera occlusion zone (`x: 385, y: 0`) |
| **Outer Display (Leading Bar)** | `0 pt` | `84 pt` (view) / `0 pt` (window) | `0 pt` | `34 pt` | `UINavigationController` injects the `84 pt` leading inset |
| **Inner Display (Full Screen)** | `82 pt` | `0 pt` | `0 pt` | `34 pt` | Top status band active; bars stay horizontal or adapt to sidebar |
| **Inner Display (Split View)** | Varies (`0–82 pt`) | Asymmetric (`84 pt` on left pane) | Asymmetric (`84 pt` on right pane) | `34 pt` | Each pane carries opposite-edge system controls |

### Layout Geometry Rules
* **Never Assume Symmetric Insets:** Avoid math like `view.bounds.width - view.safeAreaInsets.left * 2`. Always calculate usable space with `view.bounds.inset(by: view.safeAreaInsets)` in UIKit or `GeometryReader` / `onGeometryChange` in SwiftUI.
* **Avoid `UIScreen.main.bounds`:** Query container geometry and `@Environment(\.horizontalSizeClass)` (`Compact` at `466 pt` folded vs. `Regular` at `669 pt` unfolded).
* **Detect Vertical Bar Edge:** In SwiftUI, inspect `@Environment(\.toolbarVerticalEdge)` (`.leading` vs. `.trailing`) to determine which edge hosts system toolbars.

---

## 4. "Made for iPhone Duo" UI & Menu Integration Specs

To pass App Store review for the **"Made for iPhone Duo"** badge and utilize 100% of both displays:

### Menu & Vertical Rail Integration
1. **Use Native System Containers Only:** Build navigation and tab hierarchies with `NavigationStack`, `NavigationSplitView`, `.toolbar`, and `TabView` (or `UINavigationController` / `UITabBarController`). Avoid custom bottom-pinned floating tab bars that collide with vertical rails or home indicators.
2. **Provide Both SF Symbols and Titles:** Vertical side rails display only icons inside the **84 pt** column, while overflow menus display both icon and label. Always define items using `Label("Title", systemImage: "symbol.name")`.
3. **Enforce Item Priority & Ordering:**
   * Place **Back** or **Close** at the top of the vertical rail, followed by your primary action (**Done**, **Save**).
   * Assign `.visibilityPriority(_:)` to toolbar items so lower-priority actions collapse gracefully into the `...` overflow menu when a Live Activity expands downward from the top-right Dynamic Island.
4. **Route Secondary Actions to `ToolbarOverflowMenu`:** Consolidate custom drawer or "More" options into `ToolbarOverflowMenu` so they integrate natively into the side rail.
5. **Enable Sidebar Adaptation on the Inner Screen:** Apply `.tabViewStyle(.sidebarAdaptable)` (SwiftUI) or `UITabBarController.Mode.tabSidebar` (UIKit) so menus compact into the side rail when folded and expand into a full sidebar when unfolded.

### Edge-to-Edge Canvas, Hinge & State Continuity
* **Full-Bleed Backgrounds:** Apply `.ignoresSafeArea()` to background colors, maps, and media canvases so content extends behind the translucent Liquid Glass side rail while interactive buttons remain inside `safeAreaInsets`.
* **Respect `ReservedRegion` Zones:**
  * `ReservedRegion(kind: .occlusion)`: Avoid placing interactive UI inside the permanent `84 × 120 pt` upper-right camera/Dynamic Island zone on the outer display or active camera cutouts on the inner display. You can claim open space below the outer camera zone via `.reservedRegion(...)` / `UIViewReservedRegion`.
  * `ReservedRegion(kind: .division)` / `ArrangementView`: Split content cleanly around the center hinge when the device is partially folded (Flex Mode).
* **Preserve Navigation & Scroll State:** Scope navigation paths, active selections, and scroll offsets to scene-level `@Observable` / `@StateObject` models so folding or unfolding never resets user progress.

---

## 5. Pre-Submission Verification Checklist

| UI Area | Required Behavior | API / Spec |
| :--- | :--- | :--- |
| **Primary Navigation** | Single stack when folded; 2-column split when unfolded | `NavigationSplitView` / `UISplitViewController` |
| **Tab & Tool Menus** | Docks to **84 pt** trailing rail folded; shifts to outer edges in Split View | `TabView` + `.toolbar` with `Label` (icon + title) |
| **Dynamic Island Expansion** | Lower-priority buttons collapse into `...` when Live Activities expand | `.visibilityPriority(_:)` + `ToolbarOverflowMenu` |
| **Partially Folded Pose** | Content splits cleanly above/below or left/right of hinge division | `ArrangementView` / `ReservedRegion(kind: .division)` |
| **Edge-to-Edge Canvas** | Background fills 100% of screen; controls respect asymmetric insets | `.ignoresSafeArea()` + `bounds.inset(by: safeAreaInsets)` |
