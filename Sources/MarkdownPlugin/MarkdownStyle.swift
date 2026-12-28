import PluginAPI
import SwiftUI

extension MarkdownBrowser {
  static func page(_ body: String, _ plugin: PluginContext) -> String {
    func rgb(_ color: Color) -> String {
      let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
      let values = [c.redComponent, c.greenComponent, c.blueComponent].map { String(Int($0 * 255)) }
      return "rgb(\(values.joined(separator: ",")))"
    }
    let images = plugin.remoteImages ? "edit-md: https:" : "edit-md:"
    return """
      <!doctype html><meta charset="utf-8">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(images); style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
      <meta http-equiv="x-dns-prefetch-control" content="off">
      <meta name="referrer" content="no-referrer">
      <style>
      :root { color-scheme: dark; font: \(plugin.fontSize)px/1.55 -apple-system,sans-serif;
        background: \(rgb(plugin.background)); color: \(rgb(plugin.text));
        --accent: \(rgb(plugin.accent)); --muted: \(rgb(plugin.muted)); --border: #ffffff30 }
      body { margin: auto; max-width: 850px; padding: 28px; overflow-wrap: anywhere }
      h1,h2,h3,h4,h5,h6 { line-height: 1.25; margin: 1.5em 0 .65em; scroll-margin-top: 20px }
      h1,h2 { padding-bottom: .3em; border-bottom: 1px solid var(--border) }
      h3 { font-size: 1.25em } h5 { font-size: .9em } h6 { font-size: .85em; color: var(--muted) }
      body > :first-child, li > :first-child, blockquote > :first-child { margin-top: 0 }
      p,ul,ol,pre,table,details,blockquote,.alert { margin: 0 0 1em }
      ul,ol { padding-left: 2em } li > ul,li > ol { margin-bottom: 0 } li + li { margin-top: .25em }
      li:has(> input[type=checkbox]:first-child),li:has(> p:first-child > input[type=checkbox]:first-child) { list-style: none }
      input[type=checkbox] { margin-left: -1.4em; accent-color: var(--accent) }
      a,.identifier,.keyword { color: var(--accent) } a { text-decoration: none }
      a:hover { text-decoration: underline } summary { cursor: pointer }
      img { max-width: 100%; vertical-align: middle; object-fit: contain }
      hr { border: none; height: 3px; background: var(--border); margin: 1.5em 0 }
      blockquote,.alert { border-left: 4px solid var(--border); padding: 0 1em; color: var(--muted) }
      .alert { padding-block: .4em; border-color: var(--tone); color: inherit }
      .alert-title { color: var(--tone); font-weight: 600; margin-bottom: .5em }
      .alert > :last-child,blockquote > :last-child { margin-bottom: 0 }
      .note { --tone: #58a6ff } .tip { --tone: #56d364 } .important { --tone: #bc8cff }
      .warning { --tone: #e3b341 } .caution { --tone: #ff7b72 }
      table { display: block; overflow-x: auto; border-collapse: collapse; overflow-wrap: normal }
      th,td { border: 1px solid var(--border); padding: .4em .8em }
      th,tr:nth-child(even) { background: #ffffff08 }
      code,kbd,pre { font-family: ui-monospace,monospace; background: #ffffff10; border-radius: 6px }
      code,kbd { padding: .15em .35em; font-size: .9em }
      kbd { border: 1px solid var(--border); border-bottom-width: 3px }
      pre { padding: 1em; overflow: auto; tab-size: 4 }
      pre code { padding: 0; background: none; display: inline-block; padding-right: 4em }
      .code-block { position: relative }
      .code-block button { position: absolute; top: .6em; right: .6em; color: inherit; cursor: pointer;
        border: 1px solid var(--border); background: \(rgb(plugin.background)); padding: .3em .6em; border-radius: 5px }
      .keyword,.strong { font-weight: bold } .emphasis { font-style: italic }
      .function { color: var(--accent); font-style: italic }
      .value { color: \(rgb(plugin.valueColor ?? plugin.accent)) }
      .string { color: \(rgb(plugin.stringLiteral)) } .number { color: \(rgb(plugin.numberColor ?? plugin.warning)) }
      .addition { color: #56d364 } .deletion { color: #ff8181 }
      .comment,.footnotes { color: var(--muted) }
      .footnotes { border-top: 1px solid var(--border); padding-top: 1em; font-size: .9em }
      </style><body>\(body)</body>
      """
  }
}
