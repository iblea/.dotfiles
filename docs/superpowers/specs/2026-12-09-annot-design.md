# annot.nvim 설계

- 작성일: 2026-12-09
- 상태: 승인됨 (2026-12-09)

## 1. 의도

Plannotator처럼 문서/코드를 읽으면서 특정 부분에 코멘트를 달고, 모은 코멘트를 AI 코딩 에이전트(Claude Code, Codex 등)에게 넘겨 반영시키는 흐름을 **Neovim + tmux 안에서** 끝내기 위함.

- 기존 nvim 플러그인은 대부분 git diff 리뷰 도구라 "git과 무관한 마크다운/소스 파일에 코멘트 → 에이전트 전달" 용도에 맞지 않음.
- 브라우저 기반(Plannotator, crit)이나 Herdr 전용(tui-annotate)은 사용자의 nvim + tmux 환경에서 쓰기 불편함.

## 2. 목표 / 비목표 / 반목표

### 목표
- 아무 실제 텍스트 파일(markdown, java, cpp, c, python, lua, text 등 filetype 무관)에 줄/문자 범위 코멘트 추가·수정·삭제. filetype별 차이는 요약 위치·인용 형식·위치 설명에만 있음
- 코멘트는 원본 파일을 건드리지 않고 별도 저장, nvim 종료·크래시 후에도 유지
- 코멘트를 tmux의 에이전트 pane으로 **파일 경로 한 줄**로 전달 (에이전트 종류 무관)
- 마크다운은 render-markdown.nvim 렌더링 상태에서 그대로 사용 가능

### 비목표 (v1에서 안 함)
- 재앵커링 (파일이 nvim 밖에서 바뀐 뒤 코멘트 위치 재계산) → v2 후보
- 코멘트 종류 구분 (comment/delete/replace 등)
- 에이전트 훅 연동 (예: Claude Code `ExitPlanMode` 플랜 자동 리뷰)
- `$EDITOR`(Ctrl+G) 모드, 에이전트 런처/pane 태깅
- tmux 밖 전송, ssh 너머 원격 에이전트, ssh 너머 nvim에서 로컬 tmux로 전송(`LC_TMUX` 경로: export 파일이 원격에 생겨 로컬 에이전트가 읽을 수 없음)
- 같은 파일을 여러 nvim 인스턴스에서 동시에 편집하는 것의 완전한 지원 (JSON 손상·틀린 위치 표시만 막음, 인스턴스 간 표시 실시간 동기화 없음)
- 여러 파일 코멘트를 한 번에 전송
- git diff 리뷰, 실제 파일이 아닌 버퍼(diff 과거 버전, `scheme://` 버퍼, 미저장 신규 파일)
- export 파일 자동 정리

### 반목표 (기술적으로 동작해도 실패로 보는 것)
- **사용자가 지정하지 않은 tmux pane으로 전송**, 또는 에이전트가 아닌 쉘/nvim 자신에게 입력이 들어가는 것
- 원본 파일 내용 변경
- 코멘트를 **틀린 위치에 표시** (위치를 잃는 편이 틀린 위치보다 나음)
- 사용자가 지우지 않은 코멘트의 유실

## 3. 제약 (사용자 환경)

- Neovim 0.11.5 (`vim.diff` 존재, `vim.text.diff` 없음), tmux 3.6a, macOS
- nvim 설정: `~/.config/nvim` → `~/.dotfiles/vimrc/neovim` 심볼릭 링크, lazy.nvim(`lua/plugins/*.lua`, `defaults.lazy = true`), `mapleader = "s"`
- render-markdown.nvim 사용 중: `render_modes = { 'n', 'c', 'nt' }`, `anti_conceal.enabled = false` (커서 줄도 렌더링 유지)
- snacks.nvim은 **ghostty 환경일 때만 조건부 로드** (`modules/image_backend.lua`) → 의존 불가
- signcolumn 별도 설정 없음 (기본값)
- 사용자 tmux 보안 규칙: 지정한 pane 외 조작 금지, window/pane 인덱스는 재정렬로 다른 pane을 가리킬 수 있음 (과거 사고 사례 있음)
- 기존 파일 참조 전송 기능이 `luainit.lua`에 있음 (`<leader>b` / `<leader>n`, `luainit.lua:95-` 부근)
  - 에이전트 pane 마커: tmux pane 옵션 `@is_aiagent_code` (Codex는 `@is_aiagent_codex`도). `.zshrc`/`.bashrc`에서 `AIAGENTCODE` 환경변수가 있는 쉘(에이전트가 띄운 서브쉘)이 설정, `cldm`/`codm`/`idm` 런처는 시작 시 설정·종료 시 해제. rc 경로로 설정된 마커는 에이전트 종료 후에도 남을 수 있음
  - 타깃 입력: 빈 입력 = 자동 선택(현재 window의 1번 pane이 마커 pane이면 그것, 아니면 1번 window), `N` = window N의 **1번 pane**, `.N` = 현재 window의 N번 pane, `W.P`, 끝에 `a`/공백 = 절대경로
  - 전송: `@<경로>:<줄>` 을 `send-keys -l`로 입력만 하고 **Enter는 누르지 않음**, 이후 대상 pane/window로 포커스 이동
  - `LC_TMUX`/`LC_TMUX_SOCKET`으로 ssh 너머 nvim에서 로컬 tmux로 보내는 경로도 지원
- `autoread` + `checktime`(포커스, 버퍼 진입, idle) 설정 있음 → 에이전트가 파일을 고치면 곧바로 재로드되어 보관 처리가 즉시 일어남
- format-on-save 없음

## 4. 검토한 접근법

### 4.1 구현 방식
| 안 | 내용 | 결과 |
|---|---|---|
| A. 새로 만들기 | 저장·추적·표시·전송 전부 직접 구현 (Lua 약 1000줄 + 테스트) | **선택** |
| B. meow.review.nvim 위에 얹기 | 기존 저장/extmark/export 재사용, 전송 exporter만 추가 (~200줄) | 기각: 저장 위치가 프로젝트 내 `.cache/`, git 밖 파일 처리 미확인, 위치 추적 정책을 직접 제어하려면 내부 수정(포크) 필요 |
| C. 최소판 후 확장 | 저장+extmark+전송만 (~400줄) | 기각: 결국 A로 커질 가능성 높음 |

### 4.2 파일이 nvim 밖에서 바뀌었을 때
| 안 | 결과 |
|---|---|
| 재앵커링 (스냅샷 + `vim.diff` hunk 매핑) | v2 후보. 60~100줄 + 테스트, 정확도는 높지만 v1 범위 밖 |
| 전부 삭제 | 기각: 되돌릴 수 없음, 에이전트가 한 글자만 고쳐도 미전송 코멘트 유실 |
| **보관 (archived)** | **선택**: 표시에서 내리고 `list`에서 확인·재부착·삭제. 구현 비용은 삭제와 같고 유실 없음 |

### 4.3 에이전트 전달
| 안 | 결과 |
|---|---|
| **tmux pane에 export 파일 경로 한 줄 + Enter** | **선택**: 에이전트 무관(파일 읽기는 모든 에이전트 가능), 긴 붙여넣기 문제 없음 |
| 코멘트 전문 붙여넣기 | 기각: 긴 텍스트의 개행/붙여넣기 감지 문제, 입력창 오염 |
| `$EDITOR` 모드 / 에이전트 훅 | 기각(v1): 에이전트별 차이, 범위 증가 |

## 5. 명령

모든 명령은 `:Annot <sub> [args]`. 플러그인은 기본 키맵을 만들지 않음 (사용자 설정에서 지정).

| 명령 | 동작 |
|---|---|
| `:Annot add` | 코멘트 추가 또는 수정 (n / x 모드) |
| `:Annot del` | 커서 위치 코멘트 삭제 |
| `:Annot send [target]` | 현재 파일의 미전송 코멘트를 export 후 tmux pane에 경로 전송 |
| `:Annot rm` | 현재 파일의 코멘트 전부 삭제 (재확인) |
| `:Annot toggle` | 코멘트 본문 펼침/접힘 전환 (전역) |
| `:Annot list [all]` | 코멘트 목록 (기본 현재 파일, `all`이면 전체 파일) |
| `:Annot show` | 커서 줄 코멘트 전문을 커서 옆 float 팝업으로 표시 |

### 5.1 add
- 대상 판정
  - normal 모드: 커서 줄을 범위에 포함하는 표시 중인 코멘트가 있으면 **수정**. 여러 개면 범위가 가장 좁은 것 (동률이면 시작 줄이 가장 늦은 것). 없으면 커서 줄 한 줄 범위로 **추가**.
  - visual 모드: 선택 범위와 **정확히 같은** 범위의 코멘트가 있으면 수정, 아니면 추가. `v`(문자 단위)는 col 저장, `V`(줄 단위)는 col 없음. `<C-v>`(블록)는 줄 단위로 취급.
- 입력창: 화면 하단 float, `filetype=markdown` scratch 버퍼, 수정 시 기존 본문 채움.
  - `:w` 또는 `<C-s>`: 저장 후 닫기. `:q` 또는 normal `q`: 저장 없이 닫기.
  - **본문이 공백뿐이면 저장 = 삭제** (`del`과 동일).
- 이미 전송된(sent) 코멘트를 수정하면 미전송(pending)으로 되돌림.
- 거부 조건: 실제 파일이 아님(`buftype ~= ""`, `scheme://` 이름), 디스크에 파일이 없음("먼저 저장" 안내).

### 5.2 del
- 커서 줄을 포함하는 표시 중인 코멘트 1개 → 확인 없이 삭제. 여러 개 → `vim.ui.select`로 선택. 없으면 안내 메시지.

### 5.3 send
1. `$TMUX`, `$TMUX_PANE` 없으면 에러 (export도 하지 않음).
2. 현재 버퍼가 실제 파일이 아니거나 미전송 코멘트가 0개면 안내 후 종료.
3. 버퍼가 modified면 "저장하고 보낼까? [y/N]" → N이면 취소 (줄 번호를 디스크 기준으로 맞추기 위함).
4. 타깃 결정 (9장): 자동 선택 없음, 항상 pane/window 번호 입력
   - 인자가 있으면(`:Annot send 2.1`) 그것을 입력으로 사용.
   - 인자가 없으면 입력 프롬프트. 직전에 보낸 pane이 아직 있으면 그 pane의 **현재** `W.P`를 기본값으로 채워 둠 (Enter만 치면 재사용).
   - 입력을 해석해 pane id로 확정. 직전과 같은 pane이면 확인 생략, 다른 pane이면 `send` 입력 확인 (9.2).
   - 입력 프롬프트에서 빈 입력(Enter만)은 `.1`로 처리 (9.1). Esc/취소는 전송 취소.
5. 전송 직전 검증 (9.3) 실패 시 거부.
6. export 파일 생성 (10장).
7. 전송 (9.4).
8. 포함된 코멘트를 `sent`로 변경 (`sent_at`, `sent_to`, `export_path` 기록).
9. 결과 메시지: `annot: %17 (main:2.1) <- <export 경로>`.

### 5.4 rm
- "이 파일 코멘트 N개(보관 M개 포함)를 모두 지울까? [y/N]" → y면 해당 파일 JSON 삭제 + 표시 제거.

### 5.5 toggle
- 전역 상태 하나 (기본 접힘). 전환 시 로드된 모든 버퍼 재렌더.

### 5.6 list
- 자체 float 창 (snacks 비의존).
  - 항목: `<상태> <파일>:<줄>  <요약>` (상태 기호: `●` 미전송, `○` 전송됨, `⊘` 보관)
  - 커서 항목의 원문 인용 + 본문을 미리보기 영역에 표시
- 키
  - `<CR>`: 해당 위치로 이동 (원래 창에서 파일 열기). 보관 항목은 이동 불가 안내.
  - `d`: 삭제
  - `r`: 보관 항목 **재부착** — list를 연 창의 버퍼가 같은 파일일 때만, 그 창의 커서 줄 한 줄 범위로 붙이고 `pending`으로 되돌림
  - `q` / `<Esc>`: 닫기
- `all`: 저장 디렉토리의 모든 JSON을 읽어 표시 (파일 경로는 JSON의 `path` 사용).

### 5.7 show
- 실제 파일 버퍼에서만 동작. 대상은 커서 줄의 보이는 코멘트(`find_at` 순서, 보관 제외). 없으면 INFO `코멘트 없음` 후 종료.
- gitsigns `blame_line({ full = true })` 방식 float (`vim.lsp.util.open_floating_preview`, markdown, `focus_id = "annot_show"`)
  - 열려 있는 동안 다시 호출하면 float로 포커스 이동, 커서 이동 시 닫힘
- 코멘트마다 한 구획, 구획 사이는 `---` 줄
  - 헤더: `<기호> <상태> · L<a>[-<b>][ · <context>]` (`● 미전송` / `○ 전송됨 → <sent_to> · <MM-DD HH:MM 로컬>`), context는 export와 같은 `§` 규칙
  - 인용: export와 같은 규칙 (markdown은 `> `, 그 외는 filetype 펜스 코드블록, 길면 생략)
  - 빈 줄 후 본문
- 설정 `show_on_hold` (기본 `false`): 켜면 `CursorHold` 때 커서 줄에 코멘트가 있고 팝업이 없으면 포커스 이동 없이 자동 표시 (코멘트 없으면 조용히 무시)
- tmux 등 외부 명령 호출 없음

## 6. 데이터 모델과 저장

### 6.1 위치
- 코멘트: `stdpath("state")/annot/<sha256(실경로)>.json` (`~/.local/state/nvim/annot/`)
  - 실경로는 `vim.uv.fs_realpath` 결과. 심볼릭 링크로 열어도 같은 파일이면 같은 JSON.
- export: `stdpath("state")/annot/out/<파일명>-<YYYYmmdd-HHMMSS>.md`

### 6.2 형식
```json
{
  "version": 1,
  "path": "/abs/real/path/plan.md",
  "file_hash": "<sha256 of base64(file bytes)>",
  "comments": [
    {
      "id": "<랜덤 id>",
      "range": { "start_line": 12, "start_col": 0, "end_line": 14, "end_col": null },
      "quote": "선택한 원문 (원문 그대로)",
      "context": "## 2. 저장 방식",
      "body": "코멘트 본문 (마크다운)",
      "status": "pending | sent | archived",
      "dirty": false,
      "created_at": "ISO8601", "updated_at": "ISO8601",
      "sent_at": null, "sent_to": null, "export_path": null
    }
  ]
}
```
- `range`: line은 1-based, col은 0-based byte, 끝 col은 포함 범위(exclusive 여부는 구현에서 통일). col이 `null`이면 줄 단위.
- `file_hash`: `range`가 유효한 기준 파일 내용의 해시.
- `dirty`: 버퍼가 미저장(modified) 상태에서 만들어지거나 범위가 정해진 코멘트. 위치가 디스크 파일 기준이 아님을 뜻함.
- `context`: 위치 설명. 못 구하면 빈 값.
  - markdown: 가장 가까운 상위 ATX 헤딩 (코드펜스 내부 제외)
  - 그 외: 버퍼에 treesitter 파서가 있으면, 시작 위치의 상위 노드 중 타입명에 `function`/`method`/`class`/`struct`/`interface`/`enum`/`namespace`/`impl`이 들어가는 가장 가까운 노드의 이름. 이름은 `name` 필드 → `declarator` 필드를 따라간 첫 식별자(cpp 등) → 노드 첫 줄 앞부분 순으로 구함. 언어별 쿼리는 쓰지 않음.
  - 파서가 없는 파일(text 등)은 빈 값.

### 6.3 쓰기 규칙
- 코멘트 추가·수정·삭제·상태 변경 **즉시 저장**.
- 쓰기 = **디스크의 최신 JSON을 다시 읽고 → 이번 연산 하나만 적용 → 임시 파일에 쓰고 `rename`**. 같은 파일을 연 nvim 여러 개가 서로의 변경(삭제 포함)을 덮어쓰지 않음.
- 쓴 결과로 메모리 상태를 갱신.
- 코멘트가 0개가 되면 JSON 파일 삭제.

## 7. 위치 추적과 보관

- 해시는 디스크 바이트 기준(인코딩·줄바꿈 무관)이며, 코멘트 JSON이 있는 파일에서만 계산. 코멘트 없는 파일은 로드 시 JSON 존재 여부만 확인.
- nvim 안 편집: 코멘트마다 extmark(범위)를 걸어 편집을 따라감.
- `BufWritePost`: 표시 중인 코멘트의 extmark 위치를 `range`에 반영, `dirty = false`, `file_hash` = 저장된 디스크 내용 해시. 한 번의 쓰기 연산으로 처리.
- 코멘트 추가/범위 결정 시 버퍼가 modified면 그 코멘트는 `dirty = true`.
- 버퍼 로드(`BufReadPost`, 플러그인 로드 시점에 이미 열린 버퍼 포함)와 외부 변경 재로드(`FileChangedShellPost`) 시:
  1. 기존 extmark 전부 제거.
  2. 디스크 내용 해시를 **JSON(디스크 최신)의 `file_hash`**와 비교.
     - 같음: `pending`/`sent` 중 `dirty = false`인 코멘트를 `range` 위치에 표시. `dirty = true`인 코멘트는 `archived`로 변경 (저장 없이 나간 경우 위치 신뢰 불가).
     - 다름: `pending`/`sent` 전부 `archived`로 변경, `file_hash`를 현재 디스크 해시로 갱신.
  - 비교 대상이 JSON의 `file_hash`이므로, 다른 nvim 인스턴스가 정상 저장한 변경은 외부 변경으로 오판하지 않음.
- 여러 인스턴스 안전장치: `BufWritePost` 쓰기 연산에서, 디스크 JSON에는 있지만 저장하는 인스턴스가 표시하지 않던(모르는) `pending`/`sent` 코멘트는 위치를 갱신할 수 없으므로 `archived`로 변경. 다른 인스턴스가 추가한 코멘트가 새 `file_hash`와 옛 줄 번호로 남아 틀린 위치에 표시되는 것을 막음.
- **전송된 코멘트 정리** (2026-12-10 사용자 결정): 위에서 `archived`로 바꾸게 되는 코멘트 중 `status = sent`인 것은 보관하지 않고 JSON에서 삭제 (전달이 끝났고 export 파일은 `state_dir/out`에 남음). `pending`은 그대로 보관, 이미 `archived`인 것은 건드리지 않음. 삭제가 있으면 INFO `전송된 코멘트 <N>개 정리`를 한 번 표시. 마지막 코멘트가 삭제되면 JSON 파일도 삭제.
- `archived`는 화면에 표시하지 않고 `list`에서만 보임. 자동 전송 대상 아님.

## 8. 표시

- 사인 컬럼: 시작 줄 `◆`, 범위의 나머지 줄 `│`.
- 요약 (접힌 상태): 본문 첫 줄을 40 표시 칸으로 자르고 넘치면 `…`.
  - 산문 파일 (filetype이 설정 목록에 있음, 기본 `markdown text rst org tex asciidoc` + 빈 filetype): 시작 줄 **위**에 가상 줄 한 줄 `┊ ◆ <요약>`. 긴 줄이 흔해서 줄 끝 표시가 잘리기 때문.
  - 그 외 (java, cpp 등 소스): 시작 줄 **끝**에 가상 텍스트.
- 펼친 상태 (`toggle`): 범위 끝 줄 **아래**에 본문 전체를 가상 줄로 (`┊ ▸ ` 첫 줄, `┊   ` 이후 줄). 펼친 상태에서는 위쪽/줄 끝 요약 생략. 박스 테두리는 그리지 않음.
- 배경색으로 범위를 칠하지 않음 (render-markdown 배경과 충돌 방지).
- 상태별 하이라이트: `pending` 기본, `sent` 흐리게. 하이라이트 그룹은 `default link`로 정의해 색 테마에서 덮어쓸 수 있게 함 (예: `AnnotSign`, `AnnotSignSent`, `AnnotSummary`, `AnnotSummarySent`, `AnnotBody`).

## 9. 전송 (tmux)

### 9.1 타깃 입력 형식과 해석
| 입력 | 해석 |
|---|---|
| `%17` | pane id 그대로 |
| `.P` | **nvim이 도는 pane(`$TMUX_PANE`)의 window**의 pane P (window_id 기준으로 해석) |
| `W.P` | nvim이 도는 세션의 window W, pane P |
| `W` | nvim이 도는 세션의 window W의 **입력 시점 활성 pane** |
| `S:W.P` | 그대로 |
| (빈 입력) | `.1`과 동일 (nvim이 도는 window의 pane 1). 기본값이 채워져 있으면 그 값이 입력으로 들어가므로 빈 입력은 기본값을 지운 경우 |
- 세션/window가 생략된 형식은 tmux 클라이언트의 "현재 window"가 아니라 반드시 `$TMUX_PANE` 기준으로 보정한 뒤 `tmux display-message -p -t <target> '#{pane_id}'`로 pane id를 얻음.
- **해석 즉시 pane id(`%N`)로 확정**하고 이후에는 pane id만 사용 (window/pane 번호는 재정렬될 수 있음).
- 존재 여부는 tmux 종료 코드가 아니라 출력값으로 판정 (없는 대상에도 `display-message`가 exit 0인 경우가 있음, 기존 `luainit.lua` `parse_target` 주석 참고). 숫자 파싱도 기존 `parse_target`을 참고하되, `N`의 의미는 기존(window N의 1번 pane)과 달리 활성 pane.

### 9.2 확인과 기억
- 마커 기반 자동 선택은 하지 않음. 대상은 항상 사용자가 번호로 입력.
- 직전에 보낸 pane id를 nvim 인스턴스 전역으로 하나 기억. 다음 입력 프롬프트의 기본값으로만 쓰고, 표시는 그 pane의 현재 `W.P`로 다시 계산 (window 재정렬 반영). pane이 사라졌으면 기본값 없음.
- 직전과 다른 pane으로 확정되면 확인 프롬프트: `-> %17 (main:2.1, agent=claude, cwd=~/proj) 로 보내려면 send 입력: `
  - `y`가 아니라 정확히 `send`를 입력해야 진행 (앞뒤 공백 무시, 대소문자 구분). 그 외 입력, 빈 입력, Esc, <C-c>는 취소.
  - "저장하고 보낼까?"와 `rm` 재확인은 기존대로 y/N

### 9.3 전송 직전 검증 (매번)
- pane이 존재함
- pane id가 nvim 자신(`$TMUX_PANE`)이 아님
- `#{pane_in_mode} == 0` (2026-12-10 사용자 결정으로 변경): `#{pane_mode}`가 `copy-mode`/`view-mode`이면 **다른 모든 검증과 `send` 확인을 통과한 뒤에만** 전송 단계에서 `send-keys -t <pane> -X cancel`로 해제하고, 해제 후 모드가 아님을 재확인한 뒤 붙여넣기 (실패하면 붙여넣지 않음). 해제하면 INFO `<mode> 해제 후 전송`. 그 외 모드(`tree-mode`, `clock-mode` 등)는 거부. 설정 `cancel_copy_mode = true`(기본), `false`면 기존대로 copy-mode 거부. Enter 직전 재검증은 엄격하게 유지(어떤 모드도 거부).
- `#{pane_dead} == 0`, `#{pane_input_off} == 0` (최종 리뷰 반영)
- **에이전트 허용 목록** (2026-12-09 사용자 결정, 기존 "쉘이면 거부" 규칙 대체): pane의 포그라운드 프로세스 그룹(`#{pane_tty}`의 tpgid와 같은 pgid를 가진 프로세스들) 중에 이름(경로 제외 basename, 앞의 `-` 제거)이 설정 목록에 있는 프로세스가 하나라도 있어야 함. 기본 목록 `claude codex`, 설정으로 변경 가능.
  - 이유: 런처 스크립트(`-zsh → bash → claude`)로 띄운 에이전트 pane은 tmux가 `#{pane_current_command}`를 `bash`로 보고하므로 쉘 거부 규칙으로는 전송 불가. 반대로 쉘만 거부하면 ssh/mosh/vim/REPL 같은 비쉘 프로그램에 문장+Enter가 들어감. 허용 목록은 둘 다 해결.
  - 프로세스 조회는 `ps -t <tty> -o pgid=,tpgid=,comm=` (쉘 미경유, 인자 배열).
- **차단 목록**: 포그라운드 그룹에 `vi vim nvim view nano emacs less more man ssh mosh mosh-client telnet sudo su doas` 중 하나라도 있으면 거부 (에이전트와 같은 그룹이어도 에디터/원격 접속이 입력을 받는 경우 방지, 설정 `blockers`). node/python은 에이전트의 MCP 서버가 같은 그룹이므로 차단하지 않음.
- Enter 직전에 같은 검증을 한 번 더 수행, 실패하면 Enter를 보내지 않음 (붙여넣은 문장은 입력줄에 남음, 코멘트는 pending 유지).
- 하나라도 실패하면 거부하고 이유 표시, 기억된 타깃은 유지 (사용자가 새 타깃 지정).

### 9.4 전송 방식
- 보낼 문장: 템플릿(설정 가능) 기본값 `다음 파일의 리뷰 코멘트를 읽고 반영해: {path}`
- 문장은 `tmux load-buffer -b annot -`(stdin) → `tmux paste-buffer -p -d -b annot -t <pane>`로 입력. `send-keys`는 인자 끝 `;`를 tmux 명령 구분자로 해석하는 문제가 있어 텍스트 입력에 쓰지 않음.
- 짧은 지연(기본 150ms, 설정 가능) 후 `tmux send-keys -t <pane> Enter`.
- tmux 호출은 쉘을 거치지 않고 인자 배열로 실행 (`vim.system`).

## 10. export 파일 형식

````markdown
# Review comments
- File: /abs/real/path/docs/plan.md
- Sent: 2026-12-09 14:03:12

## 1. L12-14 · § 2. 저장 방식
> 선택한 원문 1행
> 선택한 원문 2행

코멘트 본문

## 2. L40-52 · parse_config
```lua
선택한 원문
```

코멘트 본문
````
- 줄 번호는 디스크 기준 (send 전에 저장을 강제하므로 버퍼와 일치).
- 인용: markdown 파일은 `> ` 인용, 그 외는 filetype 이름을 붙인 코드펜스 (filetype이 비면 이름 없이). 원문에 ``` 가 들어 있으면 펜스 길이를 늘림.
- 인용이 10줄을 넘으면 앞 5줄 + `…(N줄 생략)…` + 뒤 5줄 (설정 가능).
- 미전송(`pending`) 코멘트만, 시작 줄 순서로 포함.

## 11. 코드 배치와 로딩

```
~/.dotfiles/vimrc/neovim/local/annot.nvim/
  lua/annot/init.lua      setup, :Annot 명령 등록·분기, 설정 기본값
  lua/annot/store.lua     JSON 읽기/연산 적용/원자적 쓰기, 경로 해시
  lua/annot/track.lua     extmark, 해시 비교, 보관 판정, 저장 시 위치 반영
  lua/annot/render.lua    사인, 요약, 펼침 표시, 하이라이트 그룹
  lua/annot/input.lua     add 입력 float
  lua/annot/list.lua      list float
  lua/annot/context.lua   헤딩 / treesitter 위치 설명
  lua/annot/export.lua    export 마크다운 생성
  lua/annot/tmux.lua      타깃 해석·확인·검증·전송
  tests/                  headless 테스트
~/.dotfiles/vimrc/neovim/lua/plugins/annot.lua
  { dir = vim.fn.stdpath("config") .. "/local/annot.nvim", name = "annot",
    event = { "BufReadPost", "BufNewFile" }, cmd = "Annot", opts = {} }
```
- `lua/plugins/` 아래에 본체를 두지 않음 (lazy가 spec으로 읽음). 나중에 별도 저장소로 분리하기 쉽게 독립 디렉토리로 둠.
- lazy 로딩 특성상 첫 `BufReadPost` 이후 setup될 수 있으므로, setup 시 이미 로드된 버퍼에 7장의 로드 처리를 수행.
- 키맵 (사용자 확정, `mapleader = "s"`): `<leader>aa`·`<leader>ai` add(n/x), `<leader>ad` del, `<leader>ar` rm, `<leader>as`·`<leader>an` send, `<leader>at` toggle, `<leader>ab` show, `<leader>al` list, `<leader>aL` list all.

## 12. 테스트

- 단위/통합: `nvim --clean --headless -l tests/run.lua` (의존성 없는 간단한 assert 러너).
  - `XDG_STATE_HOME`을 임시 디렉토리로 지정해 실제 저장소와 분리.
  - 저장: 원자적 쓰기, 동시 인스턴스 연산 병합(삭제 포함), 0개 시 파일 삭제.
  - 추적: 편집 후 저장 시 위치 반영, 외부 변경 시 보관, dirty 코멘트 보관, 다른 인스턴스 정상 저장은 보관 안 됨.
  - add 판정 규칙, 빈 본문 = 삭제, sent 수정 시 pending 복귀.
  - export 형식, 인용 생략, 펜스 길이.
  - 파일 형식: markdown / java / cpp / txt / filetype 없는 파일 fixture로 요약 위치, 인용 형식, context 추출 확인. `--clean`의 번들 파서(c, lua, markdown 등)로 context를 검증하고, 파서가 없는 형식(java/cpp가 번들에 없으면)은 빈 context로 정상 동작하는지 확인.
- tmux: 사용자 tmux 서버와 격리된 서버에서만.
  - `env TMUX_SRV=<고유값> tmux -L annot-test -f /dev/null new-session -d ...`
  - 테스트 nvim의 `TMUX`, `TMUX_PANE`을 테스트 서버 값으로 덮어써 플러그인의 tmux 호출이 테스트 서버로만 가게 함.
  - 수신 pane에서 `cat > <파일>` 실행 → 전송 문장 + Enter 도착 확인. 허용 목록 밖 pane 거부, 차단 목록 거부, copy-mode/view-mode 자동 해제(다른 검증 실패 시에는 해제 안 함), 그 외 모드 거부, 자기 자신 거부, 입력 형식별 해석 확인.
- 수동 확인: render-markdown 렌더링 상태에서 요약/펼침 가상 줄과 헤딩 배경·표·코드블록 테두리의 겹침.

## 13. 결정 기록

### 사용자가 정한 것
- 처음부터 새로 만들기(A)
- 명령 6개: `add`(없으면 추가/있으면 수정), `del`(빈 본문 저장도 삭제), `send`, `rm`(재확인), `toggle`, `list`
- `send`는 tmux 전용, pane/window를 입력받아 코멘트 파일 경로를 입력·전송
- 전송 대상은 자동 선택 없이 항상 pane/window 번호를 입력받음. 기존 `<leader>b`/`<leader>n` 규칙에 맞추지 않음
- markdown뿐 아니라 java/cpp/text 등 다양한 형식이 대상
- 파일이 밖에서 바뀌면 재앵커링 대신 보관(삭제 아님)으로 감. 단 이미 전송된(`sent`) 코멘트는 보관 대신 삭제, `pending`은 보관 유지 (2026-12-10)
- 전송 대상이 copy-mode/view-mode이면 다른 검증 통과 후 해제하고 전송, 설정 `cancel_copy_mode`로 끌 수 있음 (2026-12-10)
- 새 pane 전송 확인은 `y`가 아니라 `send` 입력, 대상 입력이 비면 `.1` 처리 (2026-12-10)
- `:Annot show` 팝업 (키 `<leader>ab`), CursorHold 자동 표시 옵션은 기본 꺼짐 (2026-12-10)
- 전송 대상 pane은 포그라운드 프로세스 그룹에 허용 목록(기본 `claude`, `codex`)의 프로세스가 있을 때만 에이전트로 인정 (2026-12-09, 최종 리뷰 I3 대응)

### 설계자가 정한 것 (사용자 확인 완료)
- 기존 규칙에 맞추지 않으므로 문서 원안 유지: 전송 시 Enter까지 누름, 보낼 텍스트는 문장 템플릿 + 경로, window만 입력하면 입력 시점 활성 pane
- 입력 프롬프트 기본값 = 직전 pane의 현재 `W.P`, 같은 pane이면 확인 생략
- 산문 filetype 목록(요약 위쪽), treesitter context 이름 추출 휴리스틱
- 여러 nvim 인스턴스 안전장치(모르는 코멘트 보관), `LC_TMUX` 경로 비목표
- 코멘트 종류 없음
- 저장 위치(state 디렉토리), 연산 기반 쓰기, `dirty` 플래그로 미저장 위치 처리
- window만 입력하면 입력 시점 활성 pane으로 확정, 모든 입력은 pane id로 고정, 첫 확정 시 확인 프롬프트
- 전송 시 Enter까지 누름, 자기 자신 pane 거부 (에이전트 판별·copy-mode 처리는 위 사용자 결정)
- 보관 코멘트는 자동 전송 안 함, `list`에서 재부착/삭제
- 요약 위치: 마크다운 위쪽 한 줄, 그 외 줄 끝
- `list`는 snacks 대신 자체 float (snacks가 조건부 로드라서)
- send는 현재 파일만
- export 파일은 state 디렉토리, 자동 정리 없음

## 14. 빌더 재량 / 미확인

- 빌더 재량: 입력/목록 float의 크기·테두리, 하이라이트 기본 색, id 생성 방식, 시간 형식, 내부 모듈 경계 세부
- 미확인 (구현 중 확인)
  - render-markdown과 가상 줄 겹침 여부
  - 에이전트가 state 디렉토리(프로젝트 밖) 파일을 읽을 때 권한 확인이 뜨는지. 뜨면 에이전트 설정에 읽기 허용 추가로 해결 (예: Claude Code 권한 규칙)
  - 붙여넣기 직후 Enter가 에이전트에서 개행이 아닌 전송으로 처리되는지 (지연 값 조정 필요 여부)
