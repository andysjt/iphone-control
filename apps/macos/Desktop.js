// Keep the viewer's controls and video pipeline. The macOS toolbar owns navigation.
(() => {
  const node = id => document.getElementById(id);
  if (!node("shell")) throw Error("控制台登录已过期，请重新连接");
  const style = document.createElement("style");
  style.textContent = `
    html[data-scheme="dark"] body { background: #222125 }
    body::before, .mbar, .dev-select, #dev-toggle, .dev-close, .resizer, .scrim { display:none !important }
    #shell { display:flex; gap:0; padding:0 }
    #pane-stage { display:grid; flex:1; grid-template-rows:48px minmax(0,1fr) auto }
    #pane-dev, #pane-agent { display:none; position:relative; inset:auto; transform:none;
      width:clamp(326px,36vw,440px); border-radius:0; border:0; border-left:1px solid var(--line); box-shadow:none }
    #shell[data-panel="device"] #pane-dev, #shell[data-panel="agent"] #pane-agent { display:grid }
    #pane-dev .pane-head { justify-content:center }
    #pane-dev .seg { display:none }
    #pane-agent { order:2 }
    .stage-head { padding:0 14px; flex-wrap:nowrap }
    .stage-foot { padding-inline:14px }
    .statusbar { min-width:0; overflow:hidden }
    .dock { max-width:100%; flex-wrap:wrap }
    .type-field { min-width:140px }
    @media(max-width:830px) {
      #shell:not([data-panel="screen"]) #pane-stage { display:none }
      #pane-agent, #pane-dev { width:100% }
    }
  `;
  document.head.append(style);
  const title = document.createElement("strong");
  node("pane-dev").querySelector(".pane-head").append(title);
  const panes = ["pane-agent","pane-dev","pane-stage"].map(node);
  // The browser layout normally disables panes below desktop breakpoints.
  const enable = () => panes.forEach(p => { if (p.inert) p.inert = false; });
  const observer = new MutationObserver(enable);
  panes.forEach(p => observer.observe(p, {attributes:true,attributeFilter:["inert"]}));
  node("vt-screen").click();
  window.desktopPanel = mode => {
    const device = !["agent","screen"].includes(mode);
    node("shell").dataset.panel = device ? "device" : mode;
    if (device) {
      const tab = node("tab-" + mode);
      title.textContent = tab.textContent;
      tab.click();
    }
    enable();
    window.dispatchEvent(new Event("resize"));
  };
  window.desktopPanel("screen");
})();
