<div align="center">
  <a href="#install">
    <img width="100%" src="docs/images/hero-dark.png" alt="Tern Kit: Windows Tern용 좌측 프로젝트 대시보드, Material Icons 파일 탐색기, Tokyo Night 채팅 강조 프리셋.">
  </a>
  <p><strong>Windows용 <a href="https://stencil.so/tern">Tern</a> 워크스페이스 키트.</strong><br>좌측 접이식 프로젝트 그룹, 우측 Material Icons 파일 탐색기, 전환 가능한 채팅 마크다운 강조 프리셋, 선택형 <code>hc</code> 원격 연동 규칙을 한 번에 적용합니다.</p>
  <p>
    <a href="#install"><strong>설치</strong></a> ·
    <a href="#features"><strong>기능</strong></a> ·
    <a href="#presets"><strong>채팅 프리셋</strong></a> ·
    <a href="#remote-hc"><strong>원격 연동 (<code>hc</code>)</strong></a> ·
    <a href="https://github.com/HSoo-Kim/tern-kit/issues">이슈 제보</a><br>
    <a href="README.md">English</a> · <strong>한국어</strong>
  </p>
  <p>
    <img alt="Platform Windows" src="https://img.shields.io/badge/Windows-10%20%2F%2011-0969da?style=flat-square&amp;logo=windows">
    <img alt="For Tern" src="https://img.shields.io/badge/Tern-1.x-07837e?style=flat-square">
    <a href="https://github.com/HSoo-Kim/tern-kit/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/HSoo-Kim/tern-kit?style=flat-square&amp;color=b8790c"></a>
    <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-388641?style=flat-square"></a>
  </p>
</div>

<a id="features"></a>

## 주요 기능

- **프로젝트가 한눈에 정리되는 좌측 사이드바.** 커스텀 접이식 그룹, 개별 프로젝트 카드 접기/펼치기(`⌄` / `›`, 접힌 상태에서 탭 개수·상태 요약 표시), 드래그앤드롭 이동, 핀, 인라인 검색을 지원하며 가로 탭 모드에서 접으면 `40px` 슬림 레일로 깔끔하게 줄어듭니다.
- **프로젝트별 고유 색상과 작업 중 텍스트 그라데이션.** 12종 보정 색상을 자동 배정(우클릭 **`Change color…`**로 수동 지정 가능)하고, 작업 중인 프로젝트 이름에 은은한 그라데이션(shimmer) 효과를 표시합니다.
- **상단 탭바 및 4방향 드래그 창분할.** 가로 탭 모드 상단 탭바에서 바로 순서를 바꾸거나 아래로 끌어 반투명 4방향 + 중앙 오버레이로 분할/재분할/스왑할 수 있으며, 분할된 탭·페인은 상단 **`+ Separate tab`** 슬롯으로 끌어 단독 탭으로 분리할 수 있습니다. 선택된 프로젝트의 사이드바 탭 행에서도 동일하게 동작합니다.
- **거짓 회전 없는 실시간 에이전트 상태.** 페인 단위로 `ag.state`를 그대로 반영해 대기(`Needs you`) · 작업(`Working`) · 미확인 완료(`Done`) · 유휴(`Idle`)를 구분하고, 턴 경과 시간·비동기 Git 브랜치 배지·원키 점프(`Alt+Shift+N`)를 제공합니다.
- **부드러운 양쪽 패널 리사이즈.** 왼쪽 사이드바(`184–420px`, 기본 `276px`)와 오른쪽 Files 창(`180px–50vw`, 기본 `347px`)을 GPU 프리뷰 라인으로 조절하고 더블클릭으로 초기화합니다.
- **채팅 답변 가독성 강조.** 8종 마크다운 강조 프리셋(`Tokyo Night` 기본, `OMP Dark`, `Ember Editorial`, `Catppuccin Mocha` 등)을 채팅 본문에만 깔끔하게 적용합니다.
- **Material 아이콘 파일 탐색기.** VS Code Material Icon Theme v5.41.0(MIT)을 포함합니다.
- **개인·서버 정보 없음.** 개인 경로, 서버 IP, 프로젝트 목록, 인증 키가 전혀 들어 있지 않으며 빈 `projects.json`으로 시작합니다.

<a id="install"></a>

## 설치

| 요구 사항 | 비고 |
| --- | --- |
| **Windows 10 / 11** | PowerShell (`powershell` 또는 `pwsh`) |
| **[Tern](https://stencil.so/tern)** | `PATH`에서 `tern` 명령 실행 가능 |

```powershell
git clone https://github.com/HSoo-Kim/tern-kit.git
cd tern-kit
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

기존 `%APPDATA%\Tern\settings.json`은 `settings.json.bak-날짜시간`으로 자동 백업됩니다. 이미 설정한 플러그인 레이아웃·프리셋(`kv.json`)은 `-ResetLayout`을 주지 않으면 유지됩니다. 또한 [hc-remote-rule.md](hc-remote-rule.md) 블록을 `~\.omp\agent\AGENTS.md` 및 설치된 에이전트 전역 규칙(`~\.claude`, `~\.codex`, `~\.gemini`, `~\.config\opencode`)에 기본으로 안전하게 추가·갱신합니다(기존 파일 자동 백업, 중복 추가 없음).

| 옵션 | 설명 |
| --- | --- |
| `-SkipSettings` | 기존 `settings.json`은 그대로 두고 플러그인만 설치 |
| `-SkipHcRule` | 전역 에이전트 규칙에 `hc-remote-rule.md` 블록을 넣지 않음 |
| `-ResetLayout` | 사이드바 너비와 `Chat Emphasis` 프리셋을 기본값으로 덮어쓰기 |

## 시작하기

1. **프로젝트 추가**: 좌측 `Projects` 헤더의 **`+ → New project…`**로 로컬 폴더 또는 SSH 호스트를 등록합니다.
2. **그룹 정리**: **`+ → New group…`**으로 그룹을 만들고 프로젝트 행을 그룹 헤더로 드래그합니다. 상단 토글로 **`By group`** / **`Flat`**(`All`에서는 **`By host`**)을 전환합니다.
3. **중첩 탭·창분할 관리**: 열린 프로젝트 아바타 왼쪽의 **`⌄` / `›`**(또는 우클릭 → **Collapse tabs / Expand tabs**)로 탭이 많은 카드를 1줄 요약(개수 + 상태)으로 접고 펼 수 있습니다. 상단 탭이나 중첩 탭 행을 우클릭해 **Focus**, **Rename…**, **Clear custom name**, **Separate pane to new tab**, **Close…**를 바로 실행하고, 드래그로 4방향 분할/중앙 스왑 또는 **`+ Separate tab`** 분리를 할 수 있습니다.
4. **채팅 색 변경**: `Ctrl+Shift+P` → **`Chat Emphasis: Choose preset…`**. 한글 볼드가 두껍게 보이면 **`Toggle bold weight (600 / 700)`**으로 조절합니다.

<a id="presets"></a>

## Chat Emphasis 프리셋

<img width="100%" src="docs/images/presets-dark.png" alt="Tern #282c34 다크 배경 위 Chat Emphasis 8종 프리셋 미리보기 및 최소 WCAG 명암비.">

Tern의 `ember` 다크 페인 배경(`#282c34`) 기준 실측 명암비입니다. 목록의 **Off (Native Tern)**를 고르면 모든 오버라이드가 제거됩니다.

| 프리셋 | 특징 | 볼드 | 인라인 코드 | 최소 명암비 |
| --- | --- | --- | --- | ---: |
| **Tokyo Night** *(기본)* | 시원한 청보라 + 따뜻한 피치 볼드 | `#ff9e64` | `#73daca` | 5.56 : 1 |
| **Catppuccin Mocha** | 가장 높은 최소 명암비 파스텔 | `#f9e2af` | `#a6e3a1` | **6.65 : 1** |
| **Dracula** | 선명한 고대비 포인트 | `#ffb86c` | `#50fa7b` | 5.80 : 1 |
| **Linear Mono + Amber** | 절제된 미니멀 + 앰버 포인트 | `#ffffff` | `#93c5fd` | 5.46 : 1 |
| **Ember Editorial** | Tern 기본 `ember` 포인트 맞춤 | `#ffd7a8` | `#8fd3c8` | 4.75 : 1 |
| **OMP Dark** | `oh-my-pi` 공식 `dark.json` 기반 | `#f5f7fa` | `#e0b7ff` | 4.67 : 1 |
| **One Dark Classic** | `#282c34` 순정 궁합 | `#f5f7fa` | `#98c379` | 4.38 : 1 |
| **Gruvbox Warm** | 긴 글·논문 독서용 따뜻한 톤 | `#fe8019` | `#b8bb26` | 4.07 : 1 |

## 단축키

| 단축키 | 동작 |
| --- | --- |
| `Ctrl+Alt+P` | 프로젝트 빠른 이동 |
| `Ctrl+Alt+A` | 새 에이전트 블록 |
| `Alt+Shift+N` | 다음 `Needs you` / 미확인 `Done` 탭으로 이동 |
| `Alt+Shift+]` / `[` | 오른쪽 파일 탐색기 너비 조절 (±32px) |
| `Ctrl+=` / `Ctrl+-` / `Ctrl+0` | 글자·채팅창 확대 / 축소 / 초기화 |
| `Ctrl+Shift+P` | 명령 팔레트 (`Chat Emphasis`, 정렬, 접두사 제거, 사이드바 너비) |

<details>
<summary><strong>기본 <code>Ctrl+Shift+A</code> 단축키를 다시 쓰고 싶을 때</strong></summary>

알캡쳐(ALCapture)와 충돌하지 않도록 `settings.json`에 `"ctrl+shift+a": "unbind"`가 기본 포함돼 있습니다. 알캡쳐를 쓰지 않는다면 `%APPDATA%\Tern\settings.json`의 `"keybinds"`에서 해당 줄을 지우세요.

</details>

<a id="remote-hc"></a>

## 원격 서버 작업 즉시 감지 연동 (`hc`)

로컬 에이전트가 원격 서버에 작업을 시키고, `sleep` 폴링 없이 **끝나는 즉시** 완료 신호를 받아 로컬에서 이어서 처리하려면:

`install.ps1`이 [hc-remote-rule.md](hc-remote-rule.md) 규칙을 전역 에이전트 규칙 파일에 기본으로 넣어 줍니다(원치 않으면 `-SkipHcRule` 사용).

1. 본인 PC와 서버에 `hc`(`herdr-core`)를 설치하고 서버를 등록합니다(`hc machine ls`).
2. 이후 에이전트가 원격 작업을 `hc run --on <host> --bg --outlive-parent ...`로 실행하고 `hc wait`로 완료를 즉시 감지합니다.

<details>
<summary><strong>포함 · 제외 항목</strong></summary>

| 포함 | 제외 |
| --- | --- |
| `settings.json` (`anthracite`/`cyberpunk`, `font_size: 12`, `confirm_close: "never"`, `pane_headers: "Always"`, `auto_acp: true`, `keep_tui: ["agy"]`, `Ctrl+=`/`-`/`0` 확대·축소, `Ctrl+Shift+A` 해제) | 개인 `projects.json`, `kv.json` |
| `plugins/projects-dashboard/` (빈 템플릿) | `files.json` 최근 폴더 기록 |
| `plugins/chat-emphasis/` (8종 프리셋 + `Off`) | `host_key_v2`, `account.lock`, `pair_offers` |
| `plugins/material-icons/` (MIT, v5.41.0) | 로그, 대화 기록, 서버 IP, 로컬 경로 |
| `defaults/`, `install.ps1`, `hc-remote-rule.md` | Doriterm 동기화 코드 |

</details>

## 라이선스 및 고지

[MIT 라이선스](LICENSE)로 배포합니다. `plugins/material-icons/`의 아이콘 에셋은 [vscode-material-icon-theme](https://github.com/material-extensions/vscode-material-icon-theme)(MIT, [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)) 기반입니다. 버그나 개선 제안은 [이슈](https://github.com/HSoo-Kim/tern-kit/issues)로 남겨 주세요.

*위 미리보기 이미지는 샘플 프로젝트명으로 구성한 예시 화면입니다.*
