import CryptoKit
import Darwin
import Foundation
import JavaScriptCore

/// Runs a script widget with the JavaScript engine in macOS, so the script
/// widgets BarShelf ships need nothing installed.
///
/// Such a widget has `index.bundle.js` next to its `index.ts` in the app: the
/// script and the SDK as one plain JavaScript file, written by
/// `scripts/bundle-script-widgets.sh`. Its first line holds the digest of the
/// `index.ts` it was made from. An installed widget whose `index.ts` is one of
/// those runs the app's own bundle; any other script, edited copies included,
/// runs with Deno. A bundle inside an installed widget is never run: it could
/// do something else than the `index.ts` beside it shows.
///
/// The script runs in a process of its own (`barshelf-app script-host`) and
/// speaks the same JSON-RPC over stdin and stdout as under Deno: the
/// supervisor cannot tell them apart. It can reach nothing else, not even the
/// files of its own folder.
public enum BundledScriptRuntime {
    public static let bundleName = "index.bundle.js"
    /// `barshelf-app script-host <index.bundle.js>`
    public static let argument = "script-host"
    static let headerPrefix = "// barshelf-bundle index.ts sha256:"

    /// The widgets inside the app.
    public static var shippedWidgets: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("widgets", isDirectory: true)
    }

    /// The app's bundle made from exactly this widget's `index.ts`, if any.
    static func bundle(for widget: ScriptWidgetDescriptor, in shipped: URL) -> URL? {
        // Resolved like any entry file: a link out of the folder is refused.
        guard let main = try? WidgetEntryResolver.resolve(
                  directory: widget.directory, main: widget.manifest.entry.main, defaultName: "index.ts"),
              let source = try? Data(contentsOf: main),
              let candidates = try? FileManager.default.contentsOfDirectory(
                  at: shipped, includingPropertiesForKeys: nil)
        else { return nil }
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        return candidates.lazy.map { $0.appendingPathComponent(bundleName) }.first { bundle in
            guard let script = try? String(contentsOf: bundle, encoding: .utf8) else { return false }
            return script.hasPrefix(headerPrefix + digest + " ")
        }
    }

    /// nil when the widget has to run with Deno.
    public static func launchPlan(
        for widget: ScriptWidgetDescriptor, shipped: URL? = shippedWidgets, host: URL? = Bundle.main.executableURL
    ) -> ScriptLaunchPlan? {
        guard let host, let shipped,
              widget.manifest.entry.runtime ?? DenoRuntime.runtimeIdentifier == DenoRuntime.runtimeIdentifier,
              let bundle = bundle(for: widget, in: shipped) else { return nil }
        return ScriptLaunchPlan(
            executable: host, arguments: [argument, bundle.path], currentDirectory: widget.directory)
    }

    // MARK: - The process

    /// Runs the script until stdin closes, then exits.
    public static func run(arguments: [String]) -> Never {
        // Writing to a host that quit reports an error instead of a signal.
        signal(SIGPIPE, SIG_IGN)
        guard let path = arguments.first,
              let script = try? String(contentsOfFile: path, encoding: .utf8) else {
            write("script-host: cannot read the script\n", to: STDERR_FILENO)
            exit(66)
        }
        exit(run(script: script, name: path, input: STDIN_FILENO, output: STDOUT_FILENO, errors: STDERR_FILENO))
    }

    /// Returns the exit code. Blocks the calling thread on `input`: a script
    /// only ever does something in answer to a message.
    static func run(script: String, name: String, input: Int32, output: Int32, errors: Int32) -> Int32 {
        guard let context = JSContext() else { return 70 }
        var failed = false
        context.exceptionHandler = { _, error in
            failed = true
            write("script-host: \(error?.toString() ?? "unknown error")\n", to: errors)
        }
        let writeText: @convention(block) (Bool, String) -> Bool = { isError, text in
            write(text, to: isError ? errors : output)
        }
        context.setObject(writeText, forKeyedSubscript: "__write" as NSString)
        context.evaluateScript(prelude)
        guard !failed, let deliver = context.objectForKeyedSubscript("__deliver") else { return 70 }
        for name in ["__write", "__deliver"] {
            context.globalObject.deleteProperty(name)
        }
        context.evaluateScript(script, withSourceURL: URL(fileURLWithPath: name))
        // A script that cannot even start is a crash, as it is under Deno.
        guard !failed else { return 1 }

        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(input, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            pending.append(contentsOf: chunk[0..<count])
            // Whole lines only: a chunk may end inside a character.
            guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else { continue }
            let lines = String(decoding: pending[pending.startIndex...end], as: UTF8.self)
            pending = Data(pending[pending.index(after: end)...])
            // The engine finishes every waiting promise before this returns.
            autoreleasepool { _ = deliver.call(withArguments: [lines]) }
        }
        return 0
    }

    @discardableResult
    private static func write(_ text: String, to descriptor: Int32) -> Bool {
        var bytes = Data(text.utf8)
        while !bytes.isEmpty {
            let count = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            bytes = Data(bytes.dropFirst(count))
        }
        return true
    }

    /// The few Deno and web names the SDK uses to talk to the host. Text goes
    /// through as it is: the "bytes" the encoder returns only carry it and know
    /// their length, which is all the SDK and the widgets need.
    static let prelude = """
    (() => {
      const write = globalThis.__write;
      const waiting = [], queued = [];
      const out = (isError) => ({
        write: async (data) => {
          if (!write(isError, data.text)) throw new Error("the host is gone");
          return data.length;
        },
      });
      globalThis.TextEncoder = class {
        encode(text = "") {
          return {
            text: String(text),
            // As many bytes as UTF-8 takes; counted only when asked for.
            get length() {
              let bytes = 0;
              for (const character of this.text) {
                const code = character.codePointAt(0);
                bytes += code < 0x80 ? 1 : code < 0x800 ? 2 : code < 0x10000 ? 3 : 4;
              }
              return bytes;
            },
          };
        }
      };
      globalThis.TextDecoder = class { decode(data) { return data ? data.text : ""; } };
      globalThis.Deno = {
        stdout: out(false),
        stderr: out(true),
        stdin: { readable: { getReader: () => ({
          read: () => queued.length
            ? Promise.resolve({ value: queued.shift(), done: false })
            : new Promise((resolve) => waiting.push(resolve)),
          releaseLock: () => {},
        }) } },
      };
      globalThis.__deliver = (text) => {
        const resolve = waiting.shift();
        if (resolve) resolve({ value: { text }, done: false });
        else queued.push({ text });
      };
    })();
    """
}
