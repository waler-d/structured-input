// Injected only into the bundled editor. Reuse the editor's asynchronous host API.
(() => {
  const send = (name, ...args) => window.webkit.messageHandlers.native.postMessage([name, ...args]);
  window.addEventListener('error', event => send('editor_error', String(event.message), event.lineno));
  const api = {};
  for (const key of ['get_config', 'save_draft', 'load_draft', 'save_image', 'load_image',
    'paste_image', 'paste_text', 'copy', 'save_map', 'send', 'set_mode', 'hide', 'quit_app',
    'redock', 'begin_drag', 'open_path', 'toggle_shortcut', 'shortcut_state']) {
    api[key] = async (...args) => {
      try { return await send(key, ...args); }
      catch (e) {
        window.MI?.toast(e.message);
        if (key === 'send' || key === 'save_map') return {ok: false, error: e.message};
        return null;
      }
    };
  }
  api.set_content_height = px => send('set_content_height', px / window.devicePixelRatio);
  window.pywebview = {api};
  window.flushDraft = () => {
    if (!window.MI?._s.root) return;
    clearTimeout(draftTimer);
    const saved = cur().text;
    if (S.editing) cur().text = ED.value;
    const json = dump();
    cur().text = saved;
    return json;
  };
  document.addEventListener('DOMContentLoaded', () => {
    document.querySelector('[data-act="desktop"]').hidden = true;
    document.querySelector('[data-act="desktop"]').style.display = 'none';
    const label = document.createElement('span');
    label.id = 'targetName';
    label.style.cssText = 'margin-left:8px;font:12px -apple-system;color:#746e65';
    document.querySelector('#logo').after(label);
    const original = MI.onShow;
    MI.onShow = info => {
      label.textContent = info.name || '独立编辑 · ⇧⌘C 复制';
      original(info);
    };
    send('ready');
  });
})();
