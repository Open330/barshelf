import CryptoKit
import Darwin
import Foundation
import JavaScriptCore

/// Runs a script widget with the JavaScript engine in macOS, so the script
/// widgets BarShelf ships need nothing installed.
///
/// Such a widget carries `index.bundle.js` next to its `index.ts`: the script
/// and the SDK as one plain JavaScript file, written by
/// `scripts/bundle-script-widgets.sh`. Its first line holds the digest of the
/// `index.ts` it was made from. A copy whose `index.ts` was edited since no
/// longer matches and runs with Deno, so an edit is never silently ignored.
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

    /// The bundle to run for a widget; nil when it has none, or one made from
    /// another `index.ts`.
    public static func bundle(for widget: ScriptWidgetDescriptor) -> URL? {
        let main = widget.manifest.entry.main ?? "index.ts"
        guard main == "index.ts" || main == "./index.ts",
              // Resolved like any entry file: a link out of the folder is refused.
              let bundle = try? WidgetEntryResolver.resolve(
                  directory: widget.directory, main: bundleName, defaultName: bundleName),
              let source = try? Data(contentsOf: widget.directory.appendingPathComponent("index.ts")),
              let script = try? String(contentsOf: bundle, encoding: .utf8),
              let header = script.split(separator: "\n", maxSplits: 1).first,
              header.hasPrefix(headerPrefix)
        else { return nil }
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        return header.dropFirst(headerPrefix.count).prefix { $0 != " " } == digest ? bundle : nil
    }

    /// nil when the widget has to run with Deno.
    public static func launchPlan(
        for widget: ScriptWidgetDescriptor, host: URL? = Bundle.main.executableURL
    ) -> ScriptLaunchPlan? {
        guard let host, widget.manifest.entry.runtime ?? DenoRuntime.runtimeIdentifier == DenoRuntime.runtimeIdentifier,
              let bundle = bundle(for: widget) else { return nil }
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
    /// through as it is: the "bytes" the encoder returns only carry it, which
    /// is all the SDK's transport needs.
    static let prelude = """
    (() => {
      const write = globalThis.__write;
      const waiting = [], queued = [];
      const out = (isError) => ({
        write: async (data) => {
          if (!write(isError, data.text)) throw new Error("the host is gone");
          return data.text.length;
        },
      });
      globalThis.TextEncoder = class { encode(text = "") { return { text: String(text) }; } };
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
