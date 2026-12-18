// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum DeskHubWebUI {
    static func iconSVG() -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
          <defs>
            <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stop-color="#3b82f6"/>
              <stop offset="100%" stop-color="#6366f1"/>
            </linearGradient>
          </defs>
          <rect width="128" height="128" rx="28" fill="#0f172a"/>
          <rect x="14" y="24" width="68" height="48" rx="8" fill="none" stroke="url(#g)" stroke-width="6"/>
          <path d="M36 82h24" stroke="url(#g)" stroke-width="6" stroke-linecap="round"/>
          <rect x="74" y="46" width="38" height="62" rx="9" fill="#0f172a" stroke="#38bdf8" stroke-width="6"/>
          <circle cx="93" cy="96" r="3.5" fill="#38bdf8"/>
        </svg>
        """
    }

    static func manifestJSON(hostName: String) -> String {
        let escaped = jsonEscaped(hostName.isEmpty ? "MacSuite Desk Hub" : "\(hostName) · Desk Hub")
        return """
        {
          "name": "\(escaped)",
          "short_name": "Desk Hub",
          "start_url": "/",
          "display": "standalone",
          "background_color": "#0b1120",
          "theme_color": "#0b1120",
          "icons": [
            {
              "src": "/icon.svg",
              "sizes": "any",
              "type": "image/svg+xml",
              "purpose": "any"
            }
          ]
        }
        """
    }

    static func indexHTML(hostName: String) -> String {
        let safeHost = htmlEscaped(hostName.isEmpty ? "Mac" : hostName)
        let safeTitle = htmlEscaped(hostName.isEmpty ? "MacSuite Desk Hub" : "\(hostName) · Desk Hub")
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
        <meta name="theme-color" content="#0b1120">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
        <meta name="deskhub-host" content="\(safeHost)">
        <link rel="manifest" href="/manifest.json">
        <link rel="icon" type="image/svg+xml" href="/icon.svg">
        <title>\(safeTitle)</title>
        <style>
        :root {
          --bg: #0b1120;
          --bg2: #111827;
          --card: rgba(30, 41, 59, 0.72);
          --card-border: rgba(148, 163, 184, 0.16);
          --text: #f8fafc;
          --muted: #94a3b8;
          --accent: #38bdf8;
          --accent2: #6366f1;
          --ok: #22c55e;
          --warn: #f59e0b;
          --danger: #ef4444;
          --radius: 16px;
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0; padding: 0; min-height: 100%;
          background: radial-gradient(120% 80% at 15% 0%, #172554 0%, var(--bg) 55%);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, sans-serif;
          line-height: 1.45;
        }
        button, input, textarea { font: inherit; color: inherit; }
        .wrap { max-width: 780px; margin: 0 auto; padding: 16px 14px calc(86px + env(safe-area-inset-bottom)); }
        .topbar {
          display: flex; align-items: center; justify-content: space-between; gap: 10px;
          padding: 12px 16px; border-radius: var(--radius);
          background: var(--card); border: 1px solid var(--card-border);
          backdrop-filter: blur(18px); margin-bottom: 14px;
        }
        .brand { display: flex; align-items: center; gap: 10px; min-width: 0; }
        .brand-dot { width: 10px; height: 10px; border-radius: 50%; background: var(--ok); box-shadow: 0 0 10px var(--ok); flex-shrink: 0; }
        .brand-dot.off { background: var(--warn); box-shadow: none; }
        .brand h1 { margin: 0; font-size: 16px; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .brand small { display: block; font-size: 12px; color: var(--muted); }
        .card {
          background: var(--card); border: 1px solid var(--card-border);
          border-radius: var(--radius); padding: 15px; margin-bottom: 12px;
          backdrop-filter: blur(16px);
        }
        .card h2 { margin: 0 0 10px; font-size: 15px; font-weight: 650; display: flex; align-items: center; justify-content: space-between; gap: 8px; }
        .muted { color: var(--muted); font-size: 13px; }
        .row { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
        .spread { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
        .btn {
          border: 1px solid var(--card-border); background: rgba(51, 65, 85, 0.7);
          color: var(--text); border-radius: 11px; padding: 9px 13px; font-size: 13.5px; font-weight: 600;
          cursor: pointer; transition: transform .08s, background .15s;
          display: inline-flex; align-items: center; justify-content: center; gap: 6px;
        }
        .btn:active { transform: scale(0.97); }
        .btn:disabled { opacity: 0.45; cursor: not-allowed; }
        .btn.primary { background: linear-gradient(135deg, #0284c7, var(--accent2)); border-color: transparent; }
        .btn.danger { background: rgba(239, 68, 68, 0.22); border-color: rgba(239, 68, 68, 0.5); color: #fecaca; }
        .btn.sm { padding: 6px 10px; font-size: 12.5px; border-radius: 9px; }
        .input, .textarea {
          width: 100%; background: rgba(15, 23, 42, 0.85); border: 1px solid var(--card-border);
          border-radius: 11px; padding: 10px 12px; font-size: 14px; outline: none;
        }
        .input:focus, .textarea:focus { border-color: var(--accent); }
        .textarea { resize: vertical; min-height: 74px; }
        .pill {
          display: inline-flex; align-items: center; gap: 5px;
          padding: 4px 9px; border-radius: 999px; font-size: 11.5px; font-weight: 600;
          background: rgba(56, 189, 248, 0.14); color: #bae6fd;
        }
        .pill.off { background: rgba(148, 163, 184, 0.14); color: var(--muted); }
        .tabs {
          position: fixed; left: 0; right: 0; bottom: 0;
          background: rgba(15, 23, 42, 0.92); border-top: 1px solid var(--card-border);
          backdrop-filter: blur(18px);
          display: grid; grid-template-columns: repeat(5, 1fr);
          padding: 6px 6px calc(6px + env(safe-area-inset-bottom)); z-index: 30;
        }
        .tab-btn {
          border: none; background: transparent; color: var(--muted);
          padding: 6px 2px; border-radius: 10px; font-size: 11px; font-weight: 600;
          display: flex; flex-direction: column; align-items: center; gap: 3px; cursor: pointer;
        }
        .tab-btn .ic { font-size: 17px; line-height: 1; }
        .tab-btn.active { color: var(--accent); background: rgba(56, 189, 248, 0.12); }
        .panel { display: none; }
        .panel.active { display: block; }
        .pair-wrap { max-width: 420px; margin: 10vh auto 0; }
        .pin-input { text-align: center; font-size: 28px; letter-spacing: 8px; font-weight: 700; padding: 12px; }
        .clip-box {
          background: rgba(15, 23, 42, 0.8); border: 1px solid var(--card-border);
          border-radius: 11px; padding: 11px; font-size: 13.5px;
          white-space: pre-wrap; word-break: break-word; max-height: 180px; overflow: auto;
        }
        .drop-zone {
          border: 1.5px dashed rgba(56, 189, 248, 0.42); border-radius: 12px;
          padding: 16px; text-align: center; cursor: pointer;
          background: rgba(15, 23, 42, 0.45); transition: background .15s, border-color .15s;
        }
        .drop-zone.over { background: rgba(56, 189, 248, 0.14); border-color: var(--accent); }
        .prog-bar { height: 6px; border-radius: 99px; background: rgba(148,163,184,0.2); overflow: hidden; margin-top: 8px; display: none; }
        .prog-bar > div { height: 100%; width: 0%; background: linear-gradient(90deg, var(--accent), var(--accent2)); transition: width .12s; }
        .feed { display: flex; flex-direction: column; gap: 8px; margin-top: 10px; }
        .feed-item {
          background: rgba(15, 23, 42, 0.72); border: 1px solid var(--card-border);
          border-radius: 12px; padding: 10px 12px;
        }
        .feed-meta { font-size: 11.5px; color: var(--muted); display: flex; justify-content: space-between; margin-bottom: 4px; }
        .feed-body { font-size: 13.5px; word-break: break-word; white-space: pre-wrap; }
        .feed-link { color: var(--accent); text-decoration: underline; word-break: break-all; }
        .pad {
          width: 100%; height: 240px; border-radius: 16px;
          background: linear-gradient(160deg, rgba(30,41,59,0.9), rgba(15,23,42,0.95));
          border: 1px solid rgba(56, 189, 248, 0.32);
          touch-action: none; user-select: none; -webkit-user-select: none;
          display: flex; align-items: center; justify-content: center; text-align: center;
          color: var(--muted); font-size: 13px; padding: 14px;
        }
        .pad-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; margin-top: 10px; }
        .key-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 7px; margin-top: 10px; }
        .media-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; margin: 10px 0; }
        .media-grid .btn { padding: 16px 8px; font-size: 18px; }
        .slider { width: 100%; accent-color: var(--accent); height: 26px; }
        .toast {
          position: fixed; left: 50%; top: 18px; transform: translateX(-50%);
          background: rgba(15, 23, 42, 0.96); border: 1px solid var(--accent);
          color: var(--text); padding: 9px 15px; border-radius: 999px;
          font-size: 13px; font-weight: 600; z-index: 60; display: none;
          box-shadow: 0 10px 30px rgba(0,0,0,0.4);
        }
        .hidden { display: none !important; }
        </style>
        </head>
        <body>
        <div id="toast" class="toast"></div>

        <div id="pairView" class="wrap pair-wrap hidden">
          <div class="card">
            <h2 id="pairTitle"></h2>
            <p id="pairDesc" class="muted" style="margin-top:0"></p>
            <div style="margin:12px 0">
              <label id="pinFieldLabel" class="muted" style="display:block;margin-bottom:5px"></label>
              <input id="pinInput" class="input pin-input" type="text" inputmode="numeric" maxlength="6" autocomplete="one-time-code" placeholder="000000">
            </div>
            <div style="margin:12px 0">
              <label id="devFieldLabel" class="muted" style="display:block;margin-bottom:5px"></label>
              <input id="devNameInput" class="input" type="text" maxlength="40">
            </div>
            <p id="pairErr" style="color:#fca5a5;font-size:13px;min-height:18px;margin:6px 0"></p>
            <button id="pairBtn" class="btn primary" style="width:100%;padding:12px"></button>
          </div>
        </div>

        <div id="appView" class="wrap hidden">
          <div class="topbar">
            <div class="brand">
              <div id="connDot" class="brand-dot"></div>
              <div style="min-width:0">
                <h1 id="macTitle"></h1>
                <small id="connSub"></small>
              </div>
            </div>
            <button id="logoutTopBtn" class="btn sm"></button>
          </div>

          <!-- Overview -->
          <section id="tab-overview" class="panel active">
            <div class="card">
              <h2 id="ovCapTitle"></h2>
              <div id="capPills" class="row"></div>
            </div>
            <div class="card" id="ovClipCard">
              <h2><span id="ovClipTitle"></span><button id="ovCopyClipBtn" class="btn sm"></button></h2>
              <div id="ovClipBox" class="clip-box"></div>
            </div>
            <div class="card" id="ovMediaCard">
              <h2 id="ovMediaTitle"></h2>
              <div class="media-grid">
                <button class="btn" data-media="prev">⏮</button>
                <button class="btn primary" data-media="playPause">⏯</button>
                <button class="btn" data-media="next">⏭</button>
              </div>
              <div class="spread" style="margin-top:8px">
                <span id="ovVolLabel" class="muted"></span>
                <button id="ovMuteBtn" class="btn sm"></button>
              </div>
              <input id="ovVolSlider" class="slider" type="range" min="0" max="100" value="50">
            </div>
          </section>

          <!-- Drop & Clipboard -->
          <section id="tab-drop" class="panel">
            <div class="card" id="clipSection">
              <h2><span id="clipTitle"></span><button id="copyClipBtn" class="btn sm"></button></h2>
              <div id="clipBox" class="clip-box"></div>
              <div style="margin-top:10px">
                <textarea id="clipSendInput" class="textarea"></textarea>
                <div class="row" style="margin-top:8px">
                  <button id="clipSendBtn" class="btn primary"></button>
                  <button id="clipPasteBtn" class="btn"></button>
                </div>
              </div>
            </div>

            <div class="card" id="dropSection">
              <h2 id="dropTitle"></h2>
              <div id="dropZone" class="drop-zone">
                <div id="dropZoneText" style="font-weight:600"></div>
                <div id="dropZoneSub" class="muted" style="margin-top:4px"></div>
                <input id="fileInput" type="file" multiple class="hidden">
                <div id="uploadProg" class="prog-bar"><div id="uploadProgFill"></div></div>
              </div>
              <div class="row" style="margin-top:10px">
                <input id="noteInput" class="input" style="flex:1" type="text">
                <button id="noteSendBtn" class="btn primary"></button>
              </div>
              <div id="dropFeed" class="feed"></div>
            </div>
          </section>

          <!-- Trackpad & Keyboard -->
          <section id="tab-input" class="panel">
            <div id="inputDisabledBanner" class="card hidden">
              <h2 id="inputOffTitle"></h2>
              <p id="inputOffDesc" class="muted" style="margin:0"></p>
            </div>
            <div id="inputControls">
              <div class="card">
                <h2 id="padTitle"></h2>
                <div id="touchPad" class="pad"></div>
                <div class="pad-grid">
                  <button id="leftClickBtn" class="btn"></button>
                  <button id="rightClickBtn" class="btn"></button>
                </div>
                <div class="pad-grid">
                  <button id="scrollUpBtn" class="btn sm"></button>
                  <button id="scrollDownBtn" class="btn sm"></button>
                </div>
              </div>
              <div class="card">
                <h2 id="kbTitle"></h2>
                <div class="row">
                  <input id="kbInput" class="input" style="flex:1" type="text" autocomplete="off">
                  <button id="kbSendBtn" class="btn primary"></button>
                </div>
                <div class="key-grid">
                  <button class="btn sm" data-key="escape">Esc</button>
                  <button class="btn sm" data-key="tab">Tab</button>
                  <button class="btn sm" data-key="backspace">⌫</button>
                  <button class="btn sm" data-key="enter">↵</button>
                  <button class="btn sm" data-key="left">←</button>
                  <button class="btn sm" data-key="up">↑</button>
                  <button class="btn sm" data-key="down">↓</button>
                  <button class="btn sm" data-key="right">→</button>
                  <button class="btn sm" data-key="cmd+c">⌘C</button>
                  <button class="btn sm" data-key="cmd+v">⌘V</button>
                  <button class="btn sm" data-key="cmd+z">⌘Z</button>
                  <button class="btn sm" data-key="cmd+a">⌘A</button>
                  <button class="btn sm" data-key="space">Space</button>
                  <button class="btn sm" data-key="cmd+space">Spotlight</button>
                  <button class="btn sm" data-key="cmd+tab">⌘Tab</button>
                  <button class="btn sm" data-key="cmd+w">⌘W</button>
                </div>
              </div>
            </div>
          </section>

          <!-- Media & Volume -->
          <section id="tab-media" class="panel">
            <div id="mediaDisabledBanner" class="card hidden">
              <p id="mediaOffDesc" class="muted" style="margin:0"></p>
            </div>
            <div id="mediaControls" class="card">
              <h2 id="mediaTitle"></h2>
              <div class="media-grid">
                <button class="btn" data-media="prev">⏮</button>
                <button class="btn primary" data-media="playPause">⏯</button>
                <button class="btn" data-media="next">⏭</button>
              </div>
              <div class="spread" style="margin-top:14px">
                <span id="volLabel" class="muted"></span>
                <button id="muteBtn" class="btn sm"></button>
              </div>
              <input id="volSlider" class="slider" type="range" min="0" max="100" value="50">
              <div style="margin-top:16px">
                <div id="brightLabel" class="muted" style="margin-bottom:8px"></div>
                <div class="pad-grid">
                  <button class="btn" data-media="brightnessDown">🔅 −</button>
                  <button class="btn" data-media="brightnessUp">🔆 +</button>
                </div>
              </div>
            </div>
          </section>

          <!-- Power & Session -->
          <section id="tab-power" class="panel">
            <div class="card">
              <h2 id="powerTitle"></h2>
              <p id="powerDesc" class="muted" style="margin-top:0"></p>
              <div class="pad-grid">
                <button id="lockBtn" class="btn danger"></button>
                <button id="sleepBtn" class="btn danger"></button>
              </div>
            </div>
            <div class="card">
              <h2 id="sessionTitle"></h2>
              <p id="sessionInfo" class="muted"></p>
              <button id="logoutBtn" class="btn"></button>
            </div>
          </section>
        </div>

        <nav id="tabBar" class="tabs hidden">
          <button class="tab-btn active" data-tab="overview"><span class="ic">◉</span><span id="lblTabOv"></span></button>
          <button class="tab-btn" data-tab="drop"><span class="ic">⇄</span><span id="lblTabDrop"></span></button>
          <button class="tab-btn" data-tab="input"><span class="ic">⌨</span><span id="lblTabInput"></span></button>
          <button class="tab-btn" data-tab="media"><span class="ic">♫</span><span id="lblTabMedia"></span></button>
          <button class="tab-btn" data-tab="power"><span class="ic">⏻</span><span id="lblTabPower"></span></button>
        </nav>

        <script src="/app.js" defer></script>
        </body>
        </html>
        """
    }

    static func appJS() -> String {
        """
        (() => {
          const hostMeta = document.querySelector('meta[name="deskhub-host"]');
          const HOST_NAME = (hostMeta && hostMeta.getAttribute("content")) || "Mac";
          const IS_KO = (navigator.language || "").toLowerCase().startsWith("ko");
          const T = IS_KO ? {
            pairTitle: HOST_NAME + " · 데스크 허브 연결",
            pairDesc: "MacSuite 설정 → 데스크 허브에 표시된 6자리 PIN을 입력하세요.",
            pinField: "6자리 페어링 PIN",
            devField: "이 기기 이름",
            connect: "연결하기",
            pairing: "연결 중…",
            invalidPin: "PIN이 올바르지 않거나 연결이 제한되었습니다.",
            connected: "연결됨 (실시간 동기화)",
            reconnecting: "재연결 중…",
            disconnect: "연결 해제",
            ovCap: "허용된 기능",
            ovClip: "Mac 클립보드",
            ovMedia: "빠른 미디어 · 음량",
            copy: "복사",
            copied: "복사했습니다",
            clipTitle: "양방향 클립보드",
            clipEmpty: "(비어 있음)",
            clipPlaceholder: "Mac 클립보드로 보낼 텍스트를 입력하세요…",
            sendToMac: "Mac 클립보드로 보내기",
            pastePhone: "이 기기 클립보드 붙여넣기",
            sentClip: "Mac 클립보드로 전송했습니다",
            dropTitle: "양방향 파일 · 메모 드롭",
            dropZone: "파일 또는 사진 선택 / 끌어다 놓기",
            dropZoneSub: "최대 200 MB · Mac 지정 폴더에 자동 저장",
            notePlaceholder: "메모 또는 https:// 링크 입력…",
            send: "보내기",
            sentNote: "드롭에 추가했습니다",
            uploaded: "업로드 완료",
            uploadFail: "업로드 실패",
            download: "다운로드",
            fromMac: "Mac에서",
            fromDevice: "기기에서",
            padTitle: "원격 트랙패드",
            padHint: "한 손가락 드래그: 커서 이동 · 탭: 클릭\n두 손가락 탭: 우클릭 · 두 손가락 드래그: 스크롤",
            leftClick: "좌클릭",
            rightClick: "우클릭",
            scrollUp: "스크롤 위",
            scrollDown: "스크롤 아래",
            kbTitle: "원격 키보드 (한글·영문)",
            kbPlaceholder: "Mac에 바로 입력할 문장…",
            typeBtn: "입력",
            inputOffTitle: "원격 입력이 꺼져 있습니다",
            inputOffDesc: "MacSuite 설정 → 데스크 허브에서 ‘원격 트랙패드 · 키보드 입력 허용’을 켜고 손쉬운 사용 권한을 허용하세요.",
            mediaTitle: "미디어 · 볼륨 · 밝기",
            mediaOff: "MacSuite 설정 → 데스크 허브에서 미디어 리모컨이 꺼져 있습니다.",
            volume: "시스템 음량",
            mute: "음소거",
            unmute: "음소거 해제",
            brightness: "화면 밝기",
            powerTitle: "전원 및 잠금 제어",
            powerOffDesc: "안전 모드: MacSuite 설정 → 데스크 허브에서 ‘원격 화면 잠금 · 디스플레이 절전 허용’을 켜야 활성화됩니다.",
            powerOnDesc: "확인 창을 거쳐 Mac 화면을 잠그거나 디스플레이를 절전 상태로 전환합니다.",
            lockScreen: "화면 잠금",
            sleepDisplay: "디스플레이 절전",
            confirmLock: "지금 Mac 화면을 잠글까요?",
            confirmSleep: "지금 Mac 디스플레이를 절전 상태로 전환할까요?",
            powerDone: "명령을 전송했습니다",
            sessionTitle: "현재 세션",
            tabOv: "개요", tabDrop: "드롭", tabInput: "입력", tabMedia: "미디어", tabPower: "전원",
            capClip: "클립보드", capDrop: "파일 드롭", capMedia: "미디어", capInput: "원격 입력", capPower: "잠금/절전",
            disabledAction: "Mac에서 이 기능이 꺼져 있습니다",
            noDropYet: "주고받은 메모나 파일이 없습니다."
          } : {
            pairTitle: HOST_NAME + " · Connect Desk Hub",
            pairDesc: "Enter the 6-digit PIN shown in MacSuite Settings → Desk Hub.",
            pinField: "6-Digit Pairing PIN",
            devField: "This Device Name",
            connect: "Connect",
            pairing: "Connecting…",
            invalidPin: "Invalid PIN or temporarily rate-limited.",
            connected: "Connected (live sync)",
            reconnecting: "Reconnecting…",
            disconnect: "Disconnect",
            ovCap: "Enabled Capabilities",
            ovClip: "Mac Clipboard",
            ovMedia: "Quick Media & Volume",
            copy: "Copy",
            copied: "Copied",
            clipTitle: "Bidirectional Clipboard",
            clipEmpty: "(Empty)",
            clipPlaceholder: "Type text to push to Mac clipboard…",
            sendToMac: "Push to Mac Clipboard",
            pastePhone: "Paste from Device",
            sentClip: "Sent to Mac clipboard",
            dropTitle: "Bidirectional File & Note Drop",
            dropZone: "Tap to Choose Files/Photos or Drop Here",
            dropZoneSub: "Up to 200 MB · Saved automatically on Mac",
            notePlaceholder: "Enter a note or https:// link…",
            send: "Send",
            sentNote: "Added to drop feed",
            uploaded: "Upload complete",
            uploadFail: "Upload failed",
            download: "Download",
            fromMac: "From Mac",
            fromDevice: "From Device",
            padTitle: "Remote Trackpad",
            padHint: "1-finger drag: move · tap: click\n2-finger tap: right-click · 2-finger drag: scroll",
            leftClick: "Left Click",
            rightClick: "Right Click",
            scrollUp: "Scroll Up",
            scrollDown: "Scroll Down",
            kbTitle: "Remote Keyboard",
            kbPlaceholder: "Text to type on Mac…",
            typeBtn: "Type",
            inputOffTitle: "Remote Input is Off",
            inputOffDesc: "Enable ‘Allow Remote Trackpad & Keyboard Input’ in MacSuite Settings → Desk Hub and grant Accessibility permission.",
            mediaTitle: "Media, Volume & Brightness",
            mediaOff: "Media remote is disabled in MacSuite Settings → Desk Hub.",
            volume: "System Volume",
            mute: "Mute",
            unmute: "Unmute",
            brightness: "Display Brightness",
            powerTitle: "Lock & Display Power",
            powerOffDesc: "Safe mode: enable ‘Allow Remote Screen Lock & Display Sleep’ in MacSuite Settings → Desk Hub first.",
            powerOnDesc: "Lock this Mac or sleep its display after confirmation.",
            lockScreen: "Lock Screen",
            sleepDisplay: "Sleep Display",
            confirmLock: "Lock your Mac screen now?",
            confirmSleep: "Put your Mac display to sleep now?",
            powerDone: "Command sent",
            sessionTitle: "Current Session",
            tabOv: "Overview", tabDrop: "Drop", tabInput: "Input", tabMedia: "Media", tabPower: "Power",
            capClip: "Clipboard", capDrop: "File Drop", capMedia: "Media", capInput: "Remote Input", capPower: "Lock/Sleep",
            disabledAction: "Disabled on Mac",
            noDropYet: "No notes or files dropped yet."
          };

          const $ = (id) => document.getElementById(id);
          let state = null;
          let csrfToken = "";
          let sse = null;
          let toastTimer = null;

          function detectDeviceName() {
            const ua = navigator.userAgent || "";
            if (/iPhone/i.test(ua)) return "iPhone";
            if (/iPad/i.test(ua)) return "iPad";
            if (/Android/i.test(ua)) return "Android";
            if (/Macintosh/i.test(ua)) return "Mac Browser";
            if (/Windows/i.test(ua)) return "Windows PC";
            if (/Linux/i.test(ua)) return "Linux PC";
            return "Web Browser";
          }

          function showToast(msg) {
            const el = $("toast");
            el.textContent = msg;
            el.style.display = "block";
            clearTimeout(toastTimer);
            toastTimer = setTimeout(() => { el.style.display = "none"; }, 2200);
          }

          function initLabels() {
            $("pairTitle").textContent = T.pairTitle;
            $("pairDesc").textContent = T.pairDesc;
            $("pinFieldLabel").textContent = T.pinField;
            $("devFieldLabel").textContent = T.devField;
            $("devNameInput").value = detectDeviceName();
            $("pairBtn").textContent = T.connect;
            $("logoutTopBtn").textContent = T.disconnect;
            $("ovCapTitle").textContent = T.ovCap;
            $("ovClipTitle").textContent = T.ovClip;
            $("ovCopyClipBtn").textContent = T.copy;
            $("ovMediaTitle").textContent = T.ovMedia;
            $("clipTitle").textContent = T.clipTitle;
            $("copyClipBtn").textContent = T.copy;
            $("clipSendInput").placeholder = T.clipPlaceholder;
            $("clipSendBtn").textContent = T.sendToMac;
            $("clipPasteBtn").textContent = T.pastePhone;
            $("dropTitle").textContent = T.dropTitle;
            $("dropZoneText").textContent = T.dropZone;
            $("dropZoneSub").textContent = T.dropZoneSub;
            $("noteInput").placeholder = T.notePlaceholder;
            $("noteSendBtn").textContent = T.send;
            $("inputOffTitle").textContent = T.inputOffTitle;
            $("inputOffDesc").textContent = T.inputOffDesc;
            $("padTitle").textContent = T.padTitle;
            $("touchPad").textContent = T.padHint;
            $("leftClickBtn").textContent = T.leftClick;
            $("rightClickBtn").textContent = T.rightClick;
            $("scrollUpBtn").textContent = T.scrollUp;
            $("scrollDownBtn").textContent = T.scrollDown;
            $("kbTitle").textContent = T.kbTitle;
            $("kbInput").placeholder = T.kbPlaceholder;
            $("kbSendBtn").textContent = T.typeBtn;
            $("mediaOffDesc").textContent = T.mediaOff;
            $("mediaTitle").textContent = T.mediaTitle;
            $("brightLabel").textContent = T.brightness;
            $("powerTitle").textContent = T.powerTitle;
            $("lockBtn").textContent = T.lockScreen;
            $("sleepBtn").textContent = T.sleepDisplay;
            $("sessionTitle").textContent = T.sessionTitle;
            $("logoutBtn").textContent = T.disconnect;
            $("lblTabOv").textContent = T.tabOv;
            $("lblTabDrop").textContent = T.tabDrop;
            $("lblTabInput").textContent = T.tabInput;
            $("lblTabMedia").textContent = T.tabMedia;
            $("lblTabPower").textContent = T.tabPower;
          }

          async function apiPost(path, payload) {
            const res = await fetch(path, {
              method: "POST",
              credentials: "same-origin",
              headers: {
                "Content-Type": "application/json",
                "X-DeskHub-CSRF": csrfToken
              },
              body: JSON.stringify(payload || {})
            });
            if (res.status === 401) {
              showPairScreen("");
              throw new Error("unauthorized");
            }
            const data = await res.json().catch(() => ({}));
            if (!res.ok) throw new Error(data.error || ("HTTP " + res.status));
            return data;
          }

          function copyText(text) {
            if (!text) return;
            if (navigator.clipboard && navigator.clipboard.writeText) {
              navigator.clipboard.writeText(text).then(() => showToast(T.copied)).catch(() => fallbackCopy(text));
            } else {
              fallbackCopy(text);
            }
          }

          function fallbackCopy(text) {
            const ta = document.createElement("textarea");
            ta.value = text;
            ta.style.position = "fixed";
            ta.style.opacity = "0";
            document.body.appendChild(ta);
            ta.focus();
            ta.select();
            try { document.execCommand("copy"); showToast(T.copied); } catch (_) {}
            document.body.removeChild(ta);
          }

          function formatBytes(n) {
            if (!n || n < 0) return "";
            if (n < 1024) return n + " B";
            if (n < 1048576) return (n / 1024).toFixed(1) + " KB";
            return (n / 1048576).toFixed(1) + " MB";
          }

          function showPairScreen(errMsg) {
            if (sse) { try { sse.close(); } catch (_) {} sse = null; }
            $("appView").classList.add("hidden");
            $("tabBar").classList.add("hidden");
            $("pairView").classList.remove("hidden");
            $("pairErr").textContent = errMsg || "";
          }

          function showAppScreen() {
            $("pairView").classList.add("hidden");
            $("appView").classList.remove("hidden");
            $("tabBar").classList.remove("hidden");
          }

          function renderState(s) {
            state = s;
            if (s.csrfToken) csrfToken = s.csrfToken;
            $("macTitle").textContent = s.hostName || HOST_NAME;
            $("connSub").textContent = T.connected;
            $("connDot").classList.remove("off");

            const caps = s.capabilities || {};
            const pills = $("capPills");
            pills.textContent = "";
            [
              [T.capClip, caps.clipboard],
              [T.capDrop, caps.drop],
              [T.capMedia, caps.media],
              [T.capInput, caps.remoteInput && caps.accessibilityGranted],
              [T.capPower, caps.power]
            ].forEach(([label, on]) => {
              const span = document.createElement("span");
              span.className = "pill" + (on ? "" : " off");
              span.textContent = (on ? "● " : "○ ") + label;
              pills.appendChild(span);
            });

            // Clipboard
            const clipOn = !!caps.clipboard;
            $("ovClipCard").classList.toggle("hidden", !clipOn);
            $("clipSection").classList.toggle("hidden", !clipOn);
            const clipText = (s.clipboardText || "").trim();
            $("ovClipBox").textContent = clipText || T.clipEmpty;
            $("clipBox").textContent = clipText || T.clipEmpty;

            // Media & Volume
            const mediaOn = !!caps.media;
            $("ovMediaCard").classList.toggle("hidden", !mediaOn);
            $("mediaControls").classList.toggle("hidden", !mediaOn);
            $("mediaDisabledBanner").classList.toggle("hidden", mediaOn);
            const vol = Math.round((s.volume || 0) * 100);
            const muted = !!s.muted;
            $("ovVolSlider").value = vol;
            $("volSlider").value = vol;
            $("ovVolLabel").textContent = T.volume + ": " + vol + "%";
            $("volLabel").textContent = T.volume + ": " + vol + "%";
            $("ovMuteBtn").textContent = muted ? T.unmute : T.mute;
            $("muteBtn").textContent = muted ? T.unmute : T.mute;

            // Remote Input
            const inputOn = !!caps.remoteInput && !!caps.accessibilityGranted;
            $("inputDisabledBanner").classList.toggle("hidden", inputOn);
            $("inputControls").classList.toggle("hidden", !inputOn);

            // Power
            const powerOn = !!caps.power;
            $("powerDesc").textContent = powerOn ? T.powerOnDesc : T.powerOffDesc;
            $("lockBtn").disabled = !powerOn;
            $("sleepBtn").disabled = !powerOn;

            // Session
            $("sessionInfo").textContent = (s.deviceName || "") + " · " + (s.hostName || HOST_NAME);

            // Drop feed
            $("dropSection").classList.toggle("hidden", !caps.drop);
            const feed = $("dropFeed");
            feed.textContent = "";
            const items = s.drops || [];
            if (items.length === 0) {
              const p = document.createElement("p");
              p.className = "muted";
              p.textContent = T.noDropYet;
              feed.appendChild(p);
            } else {
              items.forEach((item) => {
                const div = document.createElement("div");
                div.className = "feed-item";
                const meta = document.createElement("div");
                meta.className = "feed-meta";
                const left = document.createElement("span");
                left.textContent = (item.direction === "fromMac" ? T.fromMac : T.fromDevice) + " · " + (item.senderName || "");
                const right = document.createElement("span");
                right.textContent = item.createdAt ? new Date(item.createdAt * 1000).toLocaleTimeString([], {hour:"2-digit",minute:"2-digit"}) : "";
                meta.appendChild(left);
                meta.appendChild(right);
                div.appendChild(meta);

                if (item.kind === "file") {
                  const row = document.createElement("div");
                  row.className = "spread";
                  const info = document.createElement("span");
                  info.className = "feed-body";
                  info.textContent = (item.fileName || "file") + (item.fileSize ? " (" + formatBytes(item.fileSize) + ")" : "");
                  row.appendChild(info);
                  if (item.fileID) {
                    const a = document.createElement("a");
                    a.className = "btn sm primary";
                    a.textContent = T.download;
                    a.href = "/api/drop/file/" + encodeURIComponent(item.fileID);
                    a.setAttribute("download", item.fileName || "");
                    row.appendChild(a);
                  }
                  div.appendChild(row);
                } else if (item.kind === "link" && item.text && /^https?:\\/\\//i.test(item.text)) {
                  const a = document.createElement("a");
                  a.className = "feed-link";
                  a.href = item.text;
                  a.target = "_blank";
                  a.rel = "noopener noreferrer";
                  a.textContent = item.text;
                  div.appendChild(a);
                } else {
                  const body = document.createElement("div");
                  body.className = "feed-body";
                  body.textContent = item.text || "";
                  div.appendChild(body);
                }
                feed.appendChild(div);
              });
            }
          }

          function startSSE() {
            if (sse) { try { sse.close(); } catch (_) {} }
            sse = new EventSource("/api/events");
            sse.addEventListener("state", (ev) => {
              try { renderState(JSON.parse(ev.data)); } catch (_) {}
            });
            sse.onerror = () => {
              $("connDot").classList.add("off");
              $("connSub").textContent = T.reconnecting;
              fetch("/api/state", { credentials: "same-origin" }).then((r) => {
                if (r.status === 401) showPairScreen("");
              }).catch(() => {});
            };
          }

          async function loadState() {
            const res = await fetch("/api/state", { credentials: "same-origin" });
            if (res.status === 401) {
              showPairScreen("");
              return false;
            }
            const data = await res.json();
            showAppScreen();
            renderState(data);
            startSSE();
            return true;
          }

          async function doPair(body) {
            $("pairBtn").disabled = true;
            $("pairBtn").textContent = T.pairing;
            $("pairErr").textContent = "";
            try {
              const res = await fetch("/api/pair", {
                method: "POST",
                credentials: "same-origin",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify(body)
              });
              const data = await res.json().catch(() => ({}));
              if (!res.ok) {
                showPairScreen(data.error || T.invalidPin);
                return;
              }
              if (data.csrfToken) csrfToken = data.csrfToken;
              await loadState();
            } catch (_) {
              showPairScreen(T.invalidPin);
            } finally {
              $("pairBtn").disabled = false;
              $("pairBtn").textContent = T.connect;
            }
          }

          function uploadFiles(fileList) {
            if (!fileList || !fileList.length) return;
            const files = Array.from(fileList);
            const prog = $("uploadProg");
            const fill = $("uploadProgFill");
            let idx = 0;

            function next() {
              if (idx >= files.length) {
                prog.style.display = "none";
                fill.style.width = "0%";
                showToast(T.uploaded);
                return;
              }
              const f = files[idx++];
              prog.style.display = "block";
              fill.style.width = "2%";
              const xhr = new XMLHttpRequest();
              xhr.open("POST", "/api/drop/upload?name=" + encodeURIComponent(f.name));
              xhr.withCredentials = true;
              xhr.setRequestHeader("X-DeskHub-CSRF", csrfToken);
              xhr.setRequestHeader("Content-Type", "application/octet-stream");
              xhr.upload.onprogress = (e) => {
                if (e.lengthComputable) {
                  fill.style.width = Math.max(4, Math.round((e.loaded / e.total) * 100)) + "%";
                }
              };
              xhr.onload = () => {
                if (xhr.status >= 200 && xhr.status < 300) {
                  next();
                } else {
                  prog.style.display = "none";
                  if (xhr.status === 401) showPairScreen("");
                  else showToast(T.uploadFail + " (" + xhr.status + ")");
                }
              };
              xhr.onerror = () => {
                prog.style.display = "none";
                showToast(T.uploadFail);
              };
              xhr.send(f);
            }
            next();
          }

          // Wire tabs
          document.querySelectorAll(".tab-btn").forEach((btn) => {
            btn.addEventListener("click", () => {
              const target = btn.dataset.tab;
              document.querySelectorAll(".tab-btn").forEach((b) => b.classList.toggle("active", b === btn));
              document.querySelectorAll(".panel").forEach((p) => p.classList.toggle("active", p.id === "tab-" + target));
            });
          });

          // Pair form
          $("pairBtn").addEventListener("click", () => {
            const pin = $("pinInput").value.replace(/\\D/g, "");
            if (pin.length !== 6) { $("pairErr").textContent = T.invalidPin; return; }
            doPair({ pin, deviceName: $("devNameInput").value.trim() || detectDeviceName() });
          });
          $("pinInput").addEventListener("keydown", (e) => {
            if (e.key === "Enter") $("pairBtn").click();
          });

          // Logout
          async function doLogout() {
            try { await apiPost("/api/logout", {}); } catch (_) {}
            csrfToken = "";
            showPairScreen("");
          }
          $("logoutTopBtn").addEventListener("click", doLogout);
          $("logoutBtn").addEventListener("click", doLogout);

          // Clipboard actions
          $("ovCopyClipBtn").addEventListener("click", () => copyText(state && state.clipboardText));
          $("copyClipBtn").addEventListener("click", () => copyText(state && state.clipboardText));
          $("clipSendBtn").addEventListener("click", async () => {
            const text = $("clipSendInput").value;
            if (!text) return;
            try {
              await apiPost("/api/clipboard", { text });
              $("clipSendInput").value = "";
              showToast(T.sentClip);
            } catch (_) { showToast(T.disabledAction); }
          });
          $("clipPasteBtn").addEventListener("click", async () => {
            if (navigator.clipboard && navigator.clipboard.readText) {
              try {
                const txt = await navigator.clipboard.readText();
                if (txt) $("clipSendInput").value = txt;
              } catch (_) {}
            }
          });

          // Drop actions
          const dz = $("dropZone");
          dz.addEventListener("click", () => $("fileInput").click());
          $("fileInput").addEventListener("change", (e) => {
            uploadFiles(e.target.files);
            e.target.value = "";
          });
          dz.addEventListener("dragover", (e) => { e.preventDefault(); dz.classList.add("over"); });
          dz.addEventListener("dragleave", () => dz.classList.remove("over"));
          dz.addEventListener("drop", (e) => {
            e.preventDefault(); dz.classList.remove("over");
            uploadFiles(e.dataTransfer.files);
          });
          $("noteSendBtn").addEventListener("click", async () => {
            const text = $("noteInput").value.trim();
            if (!text) return;
            try {
              await apiPost("/api/drop/note", { text });
              $("noteInput").value = "";
              showToast(T.sentNote);
            } catch (_) { showToast(T.disabledAction); }
          });
          $("noteInput").addEventListener("keydown", (e) => {
            if (e.key === "Enter") $("noteSendBtn").click();
          });

          // Media & volume
          document.querySelectorAll("[data-media]").forEach((btn) => {
            btn.addEventListener("click", () => {
              apiPost("/api/media", { action: btn.dataset.media }).catch(() => showToast(T.disabledAction));
            });
          });
          let volTimer = null;
          function bindVolSlider(el) {
            el.addEventListener("input", () => {
              const v = Number(el.value) / 100;
              $("ovVolSlider").value = el.value;
              $("volSlider").value = el.value;
              $("ovVolLabel").textContent = T.volume + ": " + el.value + "%";
              $("volLabel").textContent = T.volume + ": " + el.value + "%";
              clearTimeout(volTimer);
              volTimer = setTimeout(() => {
                apiPost("/api/media", { action: "setVolume", volume: v }).catch(() => {});
              }, 70);
            });
          }
          bindVolSlider($("ovVolSlider"));
          bindVolSlider($("volSlider"));
          function toggleMute() {
            apiPost("/api/media", { action: "toggleMute" }).catch(() => showToast(T.disabledAction));
          }
          $("ovMuteBtn").addEventListener("click", toggleMute);
          $("muteBtn").addEventListener("click", toggleMute);

          // Remote Trackpad (batched pointer deltas)
          const pad = $("touchPad");
          let pendingDx = 0, pendingDy = 0, pendingScrollX = 0, pendingScrollY = 0;
          let flushScheduled = false;
          function flushPad() {
            flushScheduled = false;
            if (pendingDx || pendingDy) {
              const dx = pendingDx, dy = pendingDy;
              pendingDx = 0; pendingDy = 0;
              apiPost("/api/input/pointer", { type: "move", dx, dy }).catch(() => {});
            }
            if (pendingScrollX || pendingScrollY) {
              const sx = pendingScrollX, sy = pendingScrollY;
              pendingScrollX = 0; pendingScrollY = 0;
              apiPost("/api/input/pointer", { type: "scroll", dx: sx, dy: sy }).catch(() => {});
            }
          }
          function scheduleFlush() {
            if (!flushScheduled) { flushScheduled = true; requestAnimationFrame(flushPad); }
          }

          let activeTouches = new Map();
          let maxTouchCount = 0;
          let movedDist = 0;
          let touchStartAt = 0;
          pad.addEventListener("touchstart", (e) => {
            e.preventDefault();
            if (activeTouches.size === 0) { maxTouchCount = 0; movedDist = 0; touchStartAt = Date.now(); }
            for (const t of e.changedTouches) activeTouches.set(t.identifier, { x: t.clientX, y: t.clientY });
            maxTouchCount = Math.max(maxTouchCount, activeTouches.size);
          }, { passive: false });

          pad.addEventListener("touchmove", (e) => {
            e.preventDefault();
            let dx = 0, dy = 0, count = 0;
            for (const t of e.changedTouches) {
              const prev = activeTouches.get(t.identifier);
              if (prev) {
                dx += (t.clientX - prev.x);
                dy += (t.clientY - prev.y);
                count++;
                activeTouches.set(t.identifier, { x: t.clientX, y: t.clientY });
              }
            }
            if (!count) return;
            dx /= count; dy /= count;
            movedDist += Math.hypot(dx, dy);
            if (activeTouches.size >= 2) {
              pendingScrollX += dx * 1.4;
              pendingScrollY += dy * 1.8;
            } else {
              pendingDx += dx * 1.75;
              pendingDy += dy * 1.75;
            }
            scheduleFlush();
          }, { passive: false });

          pad.addEventListener("touchend", (e) => {
            e.preventDefault();
            for (const t of e.changedTouches) activeTouches.delete(t.identifier);
            if (activeTouches.size === 0 && movedDist < 10 && (Date.now() - touchStartAt) < 280) {
              const action = maxTouchCount >= 2 ? "rightClick" : "click";
              apiPost("/api/input/pointer", { type: action }).catch(() => {});
            }
          }, { passive: false });

          // Desktop mouse drag fallback on trackpad
          let mouseDown = false, lastMX = 0, lastMY = 0;
          pad.addEventListener("mousedown", (e) => { mouseDown = true; lastMX = e.clientX; lastMY = e.clientY; });
          window.addEventListener("mousemove", (e) => {
            if (!mouseDown) return;
            pendingDx += (e.clientX - lastMX) * 1.4;
            pendingDy += (e.clientY - lastMY) * 1.4;
            lastMX = e.clientX; lastMY = e.clientY;
            scheduleFlush();
          });
          window.addEventListener("mouseup", () => { mouseDown = false; });

          $("leftClickBtn").addEventListener("click", () => apiPost("/api/input/pointer", { type: "click" }).catch(() => {}));
          $("rightClickBtn").addEventListener("click", () => apiPost("/api/input/pointer", { type: "rightClick" }).catch(() => {}));
          $("scrollUpBtn").addEventListener("click", () => apiPost("/api/input/pointer", { type: "scroll", dy: 120 }).catch(() => {}));
          $("scrollDownBtn").addEventListener("click", () => apiPost("/api/input/pointer", { type: "scroll", dy: -120 }).catch(() => {}));

          // Remote keyboard
          $("kbSendBtn").addEventListener("click", async () => {
            const text = $("kbInput").value;
            if (!text) return;
            try {
              await apiPost("/api/input/text", { text });
              $("kbInput").value = "";
            } catch (_) { showToast(T.disabledAction); }
          });
          $("kbInput").addEventListener("keydown", (e) => {
            if (e.key === "Enter") $("kbSendBtn").click();
          });
          document.querySelectorAll("[data-key]").forEach((btn) => {
            btn.addEventListener("click", () => {
              apiPost("/api/input/key", { key: btn.dataset.key }).catch(() => showToast(T.disabledAction));
            });
          });

          // Power controls (with explicit confirmation)
          $("lockBtn").addEventListener("click", () => {
            if (!confirm(T.confirmLock)) return;
            apiPost("/api/power", { action: "lock" }).then(() => showToast(T.powerDone)).catch(() => showToast(T.disabledAction));
          });
          $("sleepBtn").addEventListener("click", () => {
            if (!confirm(T.confirmSleep)) return;
            apiPost("/api/power", { action: "sleepDisplay" }).then(() => showToast(T.powerDone)).catch(() => showToast(T.disabledAction));
          });

          // Boot
          initLabels();
          const params = new URLSearchParams(window.location.search);
          const qrToken = params.get("pair");
          if (qrToken) {
            try { window.history.replaceState({}, "", "/"); } catch (_) {}
            doPair({ qrToken, deviceName: detectDeviceName() });
          } else {
            loadState().catch(() => showPairScreen(""));
          }
        })();
        """
    }

    private static func htmlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func jsonEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
