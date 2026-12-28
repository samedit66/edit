import Foundation

// Adapt the resolver to the upstream test driver's CLI, without shipping a second executable.
var args = CommandLine.arguments.dropFirst()
var filename = ".editorconfig"
var legacy = false
while let flag = args.first, flag.hasPrefix("-") {
  args = args.dropFirst()
  switch flag {
  case "-v", "--version":
    print("EditorConfig edit Version 0.17.2")
    exit(0)
  case "-f": filename = args.removeFirst()
  case "-b": legacy = args.removeFirst().compare("0.9.0", options: .numeric) == .orderedAscending
  default: exit(2)
  }
}
var resolver = EditorConfigResolver(filename: filename)
for path in args {
  if args.count > 1 { print("[\(path)]") }
  let config = resolver.resolve(URL(fileURLWithPath: path, isDirectory: false))
  let properties = legacy ? config.values : config.resolvedProperties
  for (key, value) in properties.sorted(by: { $0.key < $1.key }) { print("\(key)=\(value)") }
}
