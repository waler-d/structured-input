import AppKit
import WebKit

extension Controller {
    private func runScript(_ body: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            editor.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
                continuation.resume(with: result)
            }
        }
    }

    func didLoad() async {
        do {
            let ok = try await runScript("""
                for (let i = 0; i < 100 && !document.querySelector('.node'); i++)
                    await new Promise(resolve => setTimeout(resolve, 30));
                return !!MI._s.root && !!document.querySelector('.node');
                """)
            guard ok as? Bool == true else { throw Problem("编辑器未启动") }
            ready = true
            if !testing { return }
            guard Target.supports(name: "ChatGPT", bundleID: "com.openai.codex"),
                  !Target.supports(name: "ChatGPT", bundleID: nil)
            else { throw Problem("Codex recognition") }
            let screen = CGRect(x: -1200, y: 0, width: 1200, height: 800)
            let input = CGRect(x: -847, y: 70, width: 390, height: 52)
            guard InputLocator.score(role: "AXGroup", editable: false, focused: false,
                                     marked: true, rect: input, host: screen, pointer: .zero) != nil,
                  InputLocator.score(role: "AXTextArea", editable: false, focused: false,
                                     marked: false, rect: input, host: screen, pointer: .zero) != nil,
                  InputLocator.score(role: "AXGroup", editable: false, focused: false,
                                     marked: false, rect: input, host: screen, pointer: .zero) == nil,
                  InputLocator.score(role: "AXWebArea", editable: true, focused: true,
                                     marked: false, rect: screen, host: screen, pointer: .zero) == nil
            else { throw Problem("editor selection") }
            let placement = InputPlacement(rect: input, host: screen)
            let moved = screen.offsetBy(dx: 1200, dy: 70)
            guard placement.rect(in: moved) == input.offsetBy(dx: 1200, dy: 70)
            else { throw Problem("manual positioning") }
            guard Dock.inputFrame(input, height: 330, visible: screen) ==
                    CGRect(x: -847, y: 70, width: 390, height: 330),
                  Dock.inputFrame(input.offsetBy(dx: 790, dy: 670), height: 330, visible: screen) ==
                    CGRect(x: -390, y: 470, width: 390, height: 330)
            else { throw Problem("input alignment") }
            let result = try await runScript(#"""
                endEdit();
                const api = pywebview.api;
                const expect = (test, reason) => { if (!test) throw new Error(reason); };
                S.root = mk('测试');
                S.sel = S.root.id;
                S.root.children = [mk('子主题', '目标')];
                render();
                expect(MI.serialize() === '测试\n- 【目标】子主题', 'hierarchy');
                const canvas = document.createElement('canvas');
                canvas.width = 8; canvas.height = 8;
                await addImages([canvas.toDataURL('image/png')]);
                const msg = MI.serializeFull();
                expect(msg.images.length === 1 && msg.text.includes('[图1]'), 'image');
                const data = dump();
                expect(await api.save_draft(data), 'save draft');
                load(await api.load_draft());
                expect(MI.serialize() === msg.text, 'restore draft');
                expect((await api.load_image(msg.images[0])).startsWith('data:image/png;'), 'load png');
                const out = mapMarkdown();
                const saved = await api.save_map(out.md, out.images, '测试/导图');
                expect(saved.ok, 'write markdown');
                const blocked = await api.send('test', []);
                expect(!blocked.ok, 'standalone send must fail');
                return saved.name;
                """#)
            guard let name = result as? String else { throw Problem("missing map") }
            let file = store.saved.appendingPathComponent(name)
            let md = try String(contentsOf: file, encoding: .utf8)
            let image = file.deletingPathExtension().path + "_图片/图1.png"
            guard md.contains("子主题"), !md.contains("@@IMG"), store.fm.fileExists(atPath: image),
                  (try? store.image("../bad")) == nil,
                  try store.fm.contentsOfDirectory(atPath: store.history.path).isEmpty
            else { throw Problem("unexpected export or send") }
            print("PASS: input alignment, WebKit editor, outline, screenshot, draft, Markdown, send guard")
            try? store.fm.removeItem(at: store.root)
            exit(0)
        } catch {
            print("Editor error:", error, (error as NSError).userInfo)
            if testing { exit(1) }
            alert("编辑器加载失败，请重新打开应用。")
        }
    }
}
