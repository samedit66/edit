import AppKit
import CoreText

@MainActor
enum Preferences {
  static let shared: UserDefaults = {
    let domain = "local.edit.texteditor"
    let store =
      Bundle.main.bundleIdentifier == domain
      ? UserDefaults.standard : UserDefaults(suiteName: domain) ?? .standard
    if let previous = UserDefaults.standard.persistentDomain(forName: "local.ice.texteditor") {
      for key in ["theme", "sidebarLeft"] where store.object(forKey: key) == nil {
        store.set(previous[key], forKey: key)
      }
    }
    store.register(defaults: ["showHover": true, "hoverDelay": 400, "showQuickFix": true])
    return store
  }()
}

@MainActor
enum Typography {
  static let standard = 16
  static let range = 10...36
  static func clamp(_ size: Int) -> Int { min(range.upperBound, max(range.lowerBound, size)) }

  // Finder uses the app's Resources folder. SwiftPM supplies a resource bundle for CLI and tests.
  static let resources =
    Bundle.main.bundleIdentifier == "local.edit.texteditor" ? Bundle.main : Bundle.module

  private static let register: Void = {
    for face in ["FiraCode-Regular", "FiraCode-Bold"] {
      if let url = resources.url(forResource: face, withExtension: "ttf", subdirectory: "Fonts") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
  }()

  static func font(_ size: Int) -> NSFont {
    _ = register
    return NSFont(name: "FiraCode-Regular", size: CGFloat(size))
      ?? .monospacedSystemFont(ofSize: CGFloat(size), weight: .regular)
  }
}

extension Workspace {
  func addFontCommands(to view: NSMenu) {
    for (name, key, action) in [
      ("Larger Text", "+", #selector(larger)), ("Smaller Text", "-", #selector(smaller)),
      ("Actual Size", "0", #selector(resetSize)),
    ] {
      view.addItem(withTitle: name, action: action, keyEquivalent: key).target = self
    }
    let zoom = view.addItem(withTitle: "Larger Text", action: #selector(larger), keyEquivalent: "=")
    zoom.target = self
    zoom.isHidden = true
    zoom.allowsKeyEquivalentWhenHidden = true
  }
  @objc func larger() { showingImage ? imageControls.zoom(by: 1.25) : resizeFont(by: 1) }
  @objc func smaller() { showingImage ? imageControls.zoom(by: 0.8) : resizeFont(by: -1) }
  @objc func resetSize() { showingImage ? imageControls.actualSize() : resetFont() }
}
