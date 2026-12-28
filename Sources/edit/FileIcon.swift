import SwiftUI

struct FileIcon: View {
  let name: String

  // Seti UI (jesseweed/seti-ui) and Eiffel (file-icons/icons). Licenses in Icons/.
  static let font: NSFont? = {
    guard
      let url = Typography.resources.url(
        forResource: "seti", withExtension: "ttf", subdirectory: "Icons")
    else { return nil }
    CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    return NSFont(name: "seti", size: 21)
  }()

  static let eiffel = Typography.resources.url(
    forResource: "Eiffel", withExtension: "svg", subdirectory: "Icons"
  ).flatMap(NSImage.init(contentsOf:))

  var body: some View {
    let icon = FileMark.resolve(name)
    Group {
      if icon == .eiffel, let image = Self.eiffel {
        Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
      } else if icon == .lisp {
        Text(verbatim: "λ").font(.system(size: 15, weight: .bold))
      } else if case .seti(let glyph, _) = icon, let font = Self.font {
        Text(verbatim: glyph).font(Font(font)).fixedSize()
      } else {
        Image(systemName: "doc.text")
      }
    }
    .foregroundStyle(icon.color)
    .frame(width: 16, height: 16)
    .accessibilityHidden(true)
  }
}

enum FileMark: Equatable {
  case seti(String, Color)
  case eiffel
  case lisp
  case document

  var color: Color {
    switch self {
    case .seti(_, let color): color
    case .eiffel: .cyan
    case .lisp: .purple
    case .document: .secondary
    }
  }

  static func resolve(_ filename: String) -> FileMark {
    let name = filename.lowercased()
    switch name {
    case "dockerfile", "containerfile", ".dockerignore", "docker-compose.yml",
      "docker-compose.yaml", "compose.yml", "compose.yaml":
      return .seti("\u{E025}", .blue)
    case "makefile", "gnumakefile", "cmakelists.txt": return .seti("\u{E05F}", .orange)
    case ".gitignore", ".gitattributes", ".gitmodules", ".gitconfig", ".gitkeep", "commit_editmsg",
      "merge_msg", "tag_editmsg", "git-rebase-todo":
      return .seti("\u{E034}", .orange)
    case ".gitlab-ci.yml": return .seti("\u{E038}", .orange)
    case ".editorconfig": return .seti("\u{E026}", .gray)
    case ".env", ".env.local", ".env.example": return .seti("\u{E019}", .gray)
    case ".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile":
      return .seti("\u{E089}", .green)
    case "package.json", "package-lock.json", ".npmrc", ".npmignore": return .seti("\u{E067}", .red)
    case "yarn.lock": return .seti("\u{E0A5}", .blue)
    case "tsconfig.json": return .seti("\u{E097}", .blue)
    case "license", "licence", "license.md", "license.txt", "copying":
      return .seti("\u{E05A}", .yellow)
    case "readme", "readme.md", "readme.txt": return .seti("\u{E04D}", .blue)
    case "gemfile", "rakefile": return .seti("\u{E081}", .red)
    case "mix.exs", "mix.lock": return .seti("\u{E028}", .purple)
    case "go.mod", "go.sum": return .seti("\u{E03A}", .cyan)
    case "pom.xml": return .seti("\u{E061}", .red)
    case "jenkinsfile": return .seti("\u{E052}", .red)
    default: break
    }

    switch (name as NSString).pathExtension {
    case "txt", "log": return .seti("\u{E023}", .gray)
    case "lisp", "lsp", "cl", "el", "scm": return .lisp
    case "e", "ecf": return .eiffel
    case "sh", "bash", "zsh", "fish", "ksh": return .seti("\u{E089}", .green)
    case "c": return .seti("\u{E00C}", .cyan)
    case "h": return .seti("\u{E00C}", .purple)
    case "cpp", "cxx", "cc", "c++": return .seti("\u{E01A}", .cyan)
    case "hpp", "hxx", "hh", "h++": return .seti("\u{E01A}", .purple)
    case "cs", "csx": return .seti("\u{E00B}", .cyan)
    case "css": return .seti("\u{E01D}", .cyan)
    case "dart": return .seti("\u{E021}", .cyan)
    case "dockerfile": return .seti("\u{E025}", .blue)
    case "ex": return .seti("\u{E028}", .purple)
    case "exs": return .seti("\u{E029}", .purple)
    case "go": return .seti("\u{E03A}", .cyan)
    case "hs", "lhs": return .seti("\u{E044}", .purple)
    case "html", "htm", "xhtml", "heex", "eex": return .seti("\u{E048}", .orange)
    case "ini", "cfg", "conf", "config", "toml", "properties": return .seti("\u{E019}", .gray)
    case "java", "class": return .seti("\u{E050}", .red)
    case "js", "cjs", "mjs": return .seti("\u{E051}", .yellow)
    case "json", "jsonc", "jsonl", "json5": return .seti("\u{E055}", .yellow)
    case "jsx", "tsx": return .seti("\u{E07D}", .cyan)
    case "mk", "mak": return .seti("\u{E05F}", .orange)
    case "md", "markdown", "mdx": return .seti("\u{E060}", .cyan)
    case "m": return .seti("\u{E00C}", .yellow)
    case "mm": return .seti("\u{E01A}", .yellow)
    case "php": return .seti("\u{E070}", .purple)
    case "py", "pyi", "pyw", "pyx": return .seti("\u{E07B}", .cyan)
    case "rb": return .seti("\u{E081}", .red)
    case "rs": return .seti("\u{E082}", .gray)
    case "scss", "sass": return .seti("\u{E084}", .pink)
    case "ts", "mts", "cts": return .seti("\u{E099}", .cyan)
    case "vue": return .seti("\u{E09C}", .green)
    case "yaml", "yml": return .seti("\u{E0A6}", .purple)
    case "swift": return .seti("\u{E092}", .orange)
    case "xml", "plist", "xsd": return .seti("\u{E0A4}", .orange)
    case "sql", "sqlite", "sqlite3", "db": return .seti("\u{E022}", .yellow)
    case "lock": return .seti("\u{E05D}", .gray)
    case "diff", "patch": return .seti("\u{E034}", .orange)
    case "templ": return .seti("\u{E039}", .cyan)
    case "less": return .seti("\u{E059}", .blue)
    case "svelte": return .seti("\u{E090}", .orange)
    case "kt", "kts": return .seti("\u{E058}", .purple)
    case "scala": return .seti("\u{E086}", .red)
    case "lua": return .seti("\u{E05E}", .blue)
    case "clj", "cljs", "cljc", "edn": return .seti("\u{E013}", .green)
    case "fs", "fsx", "fsi": return .seti("\u{E02E}", .cyan)
    case "ml", "mli": return .seti("\u{E06A}", .orange)
    case "zig": return .seti("\u{E0A7}", .orange)
    case "r", "rmd": return .seti("\u{E001}", .blue)
    case "jl": return .seti("\u{E056}", .purple)
    case "pl", "pm": return .seti("\u{E06E}", .purple)
    case "ps1", "psm1": return .seti("\u{E074}", .cyan)
    case "bat", "cmd": return .seti("\u{E0A1}", .blue)
    case "ipynb": return .seti("\u{E066}", .orange)
    case "gql", "graphql": return .seti("\u{E03E}", .pink)
    case "tf", "tfvars": return .seti("\u{E093}", .purple)
    case "tex", "latex": return .seti("\u{E094}", .green)
    case "gradle": return .seti("\u{E03C}", .green)
    case "wasm": return .seti("\u{E09D}", .purple)
    case "asm", "s": return .seti("\u{E004}", .red)
    case "csv", "tsv": return .seti("\u{E01E}", .green)
    case "png", "apng", "jpg", "jpeg", "gif", "webp", "avif", "heic", "heif", "ico", "icns", "bmp",
      "tif",
      "tiff":
      return .seti("\u{E04C}", .purple)
    case "svg": return .seti("\u{E091}", .orange)
    case "ttf", "otf", "woff", "woff2": return .seti("\u{E033}", .red)
    case "pdf": return .seti("\u{E06D}", .red)
    case "mp3", "wav", "flac", "ogg", "m4a": return .seti("\u{E005}", .purple)
    case "mp4", "mov", "avi", "webm", "mkv": return .seti("\u{E09B}", .pink)
    case "zip", "gz", "tar", "rar", "7z", "bz2", "xz": return .seti("\u{E0A8}", .yellow)
    default: return .document
    }
  }
}
