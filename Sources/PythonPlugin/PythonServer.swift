import PluginAPI

public let pythonServer = LanguageServerProvider(
  id: "python.ty", name: "ty", languageID: "python", executable: "ty", arguments: ["server"])
