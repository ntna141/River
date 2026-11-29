import { LanguageDescription, LanguageSupport, StreamLanguage } from "@codemirror/language"

const legacy = (load) => async () => new LanguageSupport(StreamLanguage.define(await load()))

export const languages = [
  LanguageDescription.of({ name: "JavaScript", alias: ["js", "jsx", "javascript", "node", "mjs"], load: async () => (await import("@codemirror/lang-javascript")).javascript({ jsx: true }) }),
  LanguageDescription.of({ name: "TypeScript", alias: ["ts", "tsx", "typescript"], load: async () => (await import("@codemirror/lang-javascript")).javascript({ jsx: true, typescript: true }) }),
  LanguageDescription.of({ name: "JSON", alias: ["json", "json5", "jsonc"], load: async () => (await import("@codemirror/lang-json")).json() }),
  LanguageDescription.of({ name: "Python", alias: ["py", "python", "python3"], load: async () => (await import("@codemirror/lang-python")).python() }),
  LanguageDescription.of({ name: "CSS", alias: ["css", "scss", "less"], load: async () => (await import("@codemirror/lang-css")).css() }),
  LanguageDescription.of({ name: "HTML", alias: ["html", "xml", "svg", "vue"], load: async () => (await import("@codemirror/lang-html")).html() }),
  LanguageDescription.of({ name: "Rust", alias: ["rs", "rust"], load: async () => (await import("@codemirror/lang-rust")).rust() }),
  LanguageDescription.of({ name: "Go", alias: ["go", "golang"], load: async () => (await import("@codemirror/lang-go")).go() }),
  LanguageDescription.of({ name: "SQL", alias: ["sql", "sqlite", "postgres", "mysql"], load: async () => (await import("@codemirror/lang-sql")).sql() }),
  LanguageDescription.of({ name: "C++", alias: ["c", "cpp", "c++", "h", "hpp", "objc", "objective-c"], load: async () => (await import("@codemirror/lang-cpp")).cpp() }),
  LanguageDescription.of({ name: "Java", alias: ["java", "kotlin", "kt"], load: async () => (await import("@codemirror/lang-java")).java() }),
  LanguageDescription.of({ name: "YAML", alias: ["yaml", "yml"], load: async () => (await import("@codemirror/lang-yaml")).yaml() }),
  LanguageDescription.of({ name: "Swift", alias: ["swift"], load: legacy(async () => (await import("@codemirror/legacy-modes/mode/swift")).swift) }),
  LanguageDescription.of({ name: "Shell", alias: ["sh", "bash", "zsh", "shell", "console"], load: legacy(async () => (await import("@codemirror/legacy-modes/mode/shell")).shell) }),
  LanguageDescription.of({ name: "Ruby", alias: ["rb", "ruby"], load: legacy(async () => (await import("@codemirror/legacy-modes/mode/ruby")).ruby) }),
  LanguageDescription.of({ name: "TOML", alias: ["toml"], load: legacy(async () => (await import("@codemirror/legacy-modes/mode/toml")).toml) }),
  LanguageDescription.of({ name: "Diff", alias: ["diff", "patch"], load: legacy(async () => (await import("@codemirror/legacy-modes/mode/diff")).diff) }),
]
