import PluginAPI

public let pythonServer = LanguageServerProvider(
  id: "python.basedpyright", name: "basedpyright", languageID: "python",
  executable: "basedpyright-langserver", arguments: ["--stdio"])

package let tyServer = LanguageServerProvider(
  id: "python.ty", name: "ty", languageID: "python", executable: "ty", arguments: ["server"])
