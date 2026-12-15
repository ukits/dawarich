# Fork 변경 히스토리 (HISTORY)

이 문서는 **ukits/dawarich** fork에서 upstream 대비 무엇이, 언제, 왜 바뀌었는지를 **시간순 릴리즈 노트** 형식으로 정리한 것입니다.

| 관련 문서 | 역할 |
|-----------|------|
| [FORK_CHANGES.md](./FORK_CHANGES.md) | 기능 ID 카탈로그 (장기, 상태 갱신) |
| [docs/upstream-sync/](./docs/upstream-sync/) | upstream 동기화 **반복 절차** + **사이클별 이력** |

upstream을 올릴 때마다 새 사이클 파일을 `docs/upstream-sync/cycles/`에 추가하고, 이 HISTORY에도 동기화 완료 시 섹션을 한 블록 덧붙인다.

---

## 개요

| 항목 | 내용 |
|------|------|
| Fork 기준 (upstream) | `7b877f9` — Dawarich **1.9.2** (2026-06-25) |
| Fork 시작 | 2026-07-05 |
| 최근 sync 베이스 | upstream **1.22.0** (`0ac68e183`) — 브랜치 `sync/1.22.0` (진행 중) |
| 직전 베이스 | upstream **1.14.0** — 브랜치 `sync/1.14.0` |
| 작성자 | BYUN, SungUk |

### 한 줄 요약

1.14 fork 정책을 **1.22.0** 위에 재이식 중. Settings/Places/StationaryStops로 대체된 항목은 코드 없이 검증하고, 수동 Visit·Select Area·Points/Timeline UI는 adapted/ported로 유지. F18 velocity는 dropped.

---

## 2026-06-25 — Fork 기준점

**Upstream: Dawarich 1.9.2** (`7b877f9`)

이 시점의 upstream에는 Map v2 개선, AirTrail 연동, 공개 위치 공유, Lite/Pro 플랜 등이 포함되어 있습니다.  
이 fork는 그 위에 **개인 사용·자체 호스팅 환경에 맞춘 UI/워크플로우 개선**을 쌓아 올린 상태입니다.

---

## 2026-07-05 — 개발 환경 구축 & UI 1차 개선

Fork 직후 하루에 개발 환경 정비와 지도·Timeline·Places·Tools 화면의 1차 개선이 이루어졌습니다.

### 개발 환경

- **Dev Container** 설정 추가 — WSL/VS Code에서 컨테이너 기반 개발 가능
- **Ruby 버전 및 gem** 정렬
- **vendor / yarn** 패키지 업데이트

### 지도 · Timeline

- **Point 크기 설정** — 지도에 표시되는 포인트 크기를 사용자 설정에서 조절 가능
- **Timeline 1열 레이아웃** — 1024px 이상 너비에서도 Timeline 패널이 2열이 아닌 1열로 표시
- **Timeline 달력** — padding 추가, **요일을 일요일 시작**으로 변경
- **시간 표시 형식** — `YYYY-MM-DD hh:mm:ss` 형태로 통일

### Places · Tools · 경로

- **Places 목록** — 최신순 정렬, 각 장소의 visits 개수 표시
- **Tools — Points 선택** — Delete 버튼에 선택 구간의 **기간(날짜 범위)** 표시
- **Tools — Visit 추천** — 선택한 Points에 대해 **Track별로 분리된 Visit 추천 카드** 표시
- **경로(Route) 테이블** — 구간 열에 **시작·종료 시간** 표시
- **Edit Place** — 레이어에 **삭제 버튼** 추가

> 관련 커밋: `7b917e0` ~ `d93f8dd` (14개)

---

## 2026-07-07 — Visit 워크플로우 1차 & Place 매칭 정책

Timeline 시간 표시 변경(`38443a4`) 직후 프론트엔드 오류가 발생해 당일 보정했고, Visit 생성·표시와 관련된 핵심 로직이 들어갔습니다.

### 버그 수정

- **시간 표시 변경 후 frontend 오류** 보정 (`2ec38e1`)
- **Select Area → Visit 생성** 시 위·경도가 `0`으로 저장되던 버그 수정 (`2428b3e`)

### Visit · Place

- **Visit Card**에 **Place ID** 표시 (`b62179fb`)
- **Visit 생성 시 Track 제외** — 방문에 포함된 Point의 `velocity`를 `0.0`으로 설정해 Track 계산에서 의도적으로 제외. 해당 날짜 Track 삭제 후 재계산. Visit 삭제 시 velocity 복구 및 재계산 (`70e7bb0`)
- **Place 자동 매칭 정책 변경** — 좌표상 가장 가까운 Place를 무조건 고르지 않음. 반경(50m) 내 **이름이 같은** Place가 있으면 사용하고, 없으면 Visit 이름과 같은 **새 Place**를 생성 (`66fc9bb`)

> 이 시점부터 “머물렀던 장소”를 수동으로 기록할 때, **이름 기준 Place 정책**과 **Track에서 정지 구간 제외**라는 두 축이 fork의 핵심 방향으로 자리 잡기 시작했습니다.

---

## 2026-07-18 — Visit ↔ Track 완전 연동 & Places 대량 관리

약 10일간의 공백 뒤, Visit·Track·Place 도메인을 **데이터 일관성** 관점에서 마무리하는 작업이 집중되었습니다.

### Visit · Track (핵심)

1. **`visit_id` 할당** (`5b9eb1c`)  
   수동 Visit 생성 시 Visit 레코드만 만들고 Point와 연결하지 않던 문제를 수정. 방문 시간 범위 내 모든 Point에 `visit_id`를 할당하여, velocity `0` 처리·Track 제외 대상과 **동일한 Point 집합**을 사용.

2. **Visit 삭제 시 정리** (`841bf68`)  
   삭제 시 `raw_data.properties.speed` 기준으로 velocity 복원, `visit_id` 해제, Track/Stats 재계산.

3. **Track 세그먼트 분리** (`17c7422`)  
   방문에 속한 Point는 Track에 포함되지 않도록 Ruby(`Tracks::Segmentation`)와 SQL(`Track.segment_points_in_sql`) 경로 모두 수정.  
   - 시간·거리 간격과 무관하게 Track이 **방문 직전에 종료**, 방문 이후 첫 비-방문 Point에서 **새 Track 시작**
   - 방문으로 나뉜 Track이 다시 병합되지 않도록 가드 추가
   - 오펀 Point 재흡수 시에도 방문 Point 제외

> **사용자 관점:** 지도에서 “정지(방문)” 구간과 “이동(경로)” 구간이 명확히 분리되어, 수동으로 기록한 Visit이 경로선에 끼어들지 않습니다.

### Places 목록

- **일괄 삭제** — 체크박스 + `bulk_destroy` (최대 500건, 50건 배치, `Visits::BulkDestroy` 패턴)
- **Last Visited** 열 — 장소별 최근 방문 일자
- **Source** 열 및 Name/Source **검색 필터**
- 좌표 **소수점 6자리 zerofill** 표시

> 관련 커밋: `5b9eb1c`, `841bf68`, `17c7422`, `7492f10`

---

## 2026-07-19 — Points 목록 강화

Points 관리 화면을 Visit/Track 디버깅·정리에 쓰기 쉽게 확장했습니다.

### Points 목록 (`e9111da`)

- **ID** 열 추가 (체크박스와 Address 사이)
- **Visit ID**, **Track ID** 열 추가 (Speed 앞)
- **고도(Alt)** 표시, 좌표 6자리 zerofill
- 검색 필터에 **Visit ID**, **Track ID** 추가 (정렬·삭제 후에도 유지)

> Visit/Track 연동 작업(7/18)의 후속으로, “이 Point가 어느 Visit/Track에 속하는지”를 목록에서 바로 확인·필터링할 수 있게 되었습니다.

---

## 주제별 요약 (기능 관점)

| 주제 | 주요 변화 | 기간 |
|------|-----------|------|
| 개발 환경 | Dev Container, Ruby/gem, yarn/vendor | 2026-07-05 |
| 지도 · Timeline | Point 크기, 1열 레이아웃, 달력·시간 표시 | 2026-07-05 ~ 07-07 |
| Places | 정렬·visits 수, 삭제, 일괄 삭제·검색·Last Visited | 2026-07-05 ~ 07-18 |
| Points | Delete 기간 표시, ID·Visit/Track·고도·필터 | 2026-07-05, 07-19 |
| Visit · Track | 수동 생성/삭제, velocity·visit_id, Track 분리, Place 이름 매칭 | 2026-07-07 ~ 07-18 |
| Tools | Track별 Visit 추천, Select Area 버그 수정 | 2026-07-05 ~ 07-07 |

---

## 주요 서비스 · 파일 (참고)

Visit/Track 연동과 관련된 핵심 코드:

| 파일 | 역할 |
|------|------|
| `app/services/visits/create.rb` | 수동 Visit 생성, Place 매칭, `visit_id` 할당 |
| `app/services/visits/side_effects.rb` | 생성/삭제 시 velocity·Track·Stats 부수효과 |
| `app/services/visits/place_finder.rb` | 감지 Visit의 Place 매칭 (manual Place 우선) |
| `app/services/visits/bulk_destroy.rb` | Visit/Place 일괄 삭제 |
| `app/services/tracks/segmentation.rb` | Track 세그먼트 — 방문 Point 제외·경계 분리 |

---

## 2026-08-31 — Upstream 1.14.0 동기화

**사이클:** [docs/upstream-sync/cycles/2026-08-1.9.2-to-1.14.0.md](docs/upstream-sync/cycles/2026-08-1.9.2-to-1.14.0.md) · 브랜치 `sync/1.14.0` · 베이스 `8754f23`

upstream 1.14.0 위에 fork 카탈로그(F01–F19)를 cherry-pick 없이 **기능 단위로 재이식**했다. Visit detection v3·tombstone은 유지했다.

### 이식 요약

| 영역 | ID | 결과 |
|------|-----|------|
| Dev env | F01 | **defer** — 1.14 기본 Ruby/devcontainer |
| 지도·Timeline·Route | F02–F07 | adapted/ported (MapLibre·MVT·ISO 시각·일요일 달력 등) |
| Places / Points / Tools | F08–F12, F14–F15 | adapted (active visits, 목록·필터, Select Area 좌표) |
| Visit Create | F16–F17 | adapted/ported — 50m 동명 Place, 시간 범위 `visit_id` |
| Track 제외 | F19 | ported — `visit_id` Point 제외·경계 분리 |
| Track별 Visit 카드 | F13 | adapted — Select Area pending 카드 |
| SideEffects velocity | F18 | **defer** (폐기 아님) — F19로 Track UX를 쓰며 필요성 재판단 |

### 제품 관점

- 수동 Visit 생성 → Place 이름 매칭 → Point에 `visit_id` → Track에서 Visit 구간 제외
- Tools Select Area → Track별 Visit 추천 → 좌표·시간 prefill
- velocity=0 / 삭제 시 복원(F18)은 아직 없음. soft-delete(tombstone)와 충돌을 피하기 위해 보류

### 다음 단계

- `sync/1.14.0`을 fork 메인라인(`master`)에 통합할지 결정
- 사용 후 F18 필요성 재판단, F01은 로컬 환경이 필요할 때

---

## 2026-11-08 — Upstream 1.22.0 동기화 (진행 중)

**브랜치:** `sync/1.22.0` (base `1.22.0` / `0ac68e183`)  
**참고:** `sync/1.14.0` @ `9ffd211`  
**사이클:** [docs/upstream-sync/cycles/2026-11-1.14.0-to-1.22.0.md](./docs/upstream-sync/cycles/2026-11-1.14.0-to-1.22.0.md)

### 코드 이식

- F07 Route 구간 시각, F12 Points 열·필터, F02 Point 반경, F03/F04 Timeline 1열, F15 Place ID
- F16 이름+50m Place 매칭, F17 수동 Visit `visit_id`, F11 Delete 기간, F13 Track/Visit pending 카드

### Upstream 대체 (코드 없음 · 검증)

| ID | @버전 |
|----|-------|
| F05, F06 | 1.18.0 Settings 날짜·주시작 |
| F08–F10 | 1.19.0 Places 대개편 |
| F14 | 1.21.0 Create Visit draft |
| F19 | 1.22.0 StationaryStops |

### 폐기

- F18 velocity SideEffects — `raw_data` 복원 경로 불가.

### F18 — 범위 재계산 (1.22 릴리즈 수정)

- 제목은 Visit SideEffects (velocity). velocity 복원은 계속 포기
- Visit이 들어오면 이전 Visit부터 다음 Visit까지 Track을 재계산한다

### F15 — Place ID 로케일 따옴표 (1.22 추가 수정)

- F15의 버그. `Place #%{id}`를 따옴표로 감싸 YAML `#` 주석으로 id가 잘리지 않게 함 (PR #2, `8acef9090`)
- visit card·로케일 interpolation에 id가 남음. 타임라인 행의 `#id` 표기는 F22

### F24 — Place / Visit 마커 크기

- 지도 설정의 Point Size 바로 아래 Place / Visit Size. 키는 `place_radius` (2–12px, 기본 10)
- 그 값이 Place 중심 원과 Visit 원의 `circle-radius`를 같이 바꾼다
- 원 아래 명칭은 반지름 1px 감소마다 원에 0.5px 다가가고, 1px 증가마다 0.5px 멀어진다

### F22 — Timeline 의 Visit 종료시간 표시

- 시작 시각 아래 종료 시각. 종료 시각은 `- `와 `oklch(var(--bc) / 0.4)`
- `.visit-status-dot`은 행 위·아래 같은 여백의 세로 막대 (`--tl-dot-y`·`--tl-dot-bottom` 각 0.45rem, `.visit-row` padding-top 0.42rem)
- place id는 `#id`만. 막대·종료 시각 줄은 PR #3 (`4a6c91962`), `#id`·`- `·여백은 이 커밋이 최종

### F23 — Timeline에서 추천 Visit 확정 (2026-11-29)

- suggested 이름 뒤에 주황 점(4px, `#f59e0b`). confirmed에는 점이 없다. 행 호버 확정 버튼은 없다
- 수정 레이어에서 Delete 왼쪽 Confirm이 그 Visit을 confirmed로 바꾼다
- 달력 `.suggestion-dot`은 1.14 이전 포크와 같이 날짜 칸 우측 상단
- Select 일괄 확정은 선택된 Visit을 모두 confirmed로 바꾼다

### 남은 일

- superseded 항목 수동 UI 검증
- `sync/1.22.0` 메인라인 통합 여부

---

## 2026-11-29 — F25 Visit 수정 레이어

- Attached place 라벨과 Create New Visit의 Place 라벨, 그 아래 구분선을 뺀다
- 후보 글자·설명은 visit-row와 같다. 저장된 Place는 `Place #id · 거리m · 방문 수 visits`. 지오코딩 후보는 그 형식이 아니다
- 이름 위에 Start time을 두고, 그 다음 줄에 End time을 둔다. 둘 다 `datetime-local` `step=1`, 값은 `YYYY-MM-DDTHH:mm:ss`. 입력한 창의 포인트만 지도에 바로 보이고, 서버 방문 시각은 바꾸지 않는다

---

## 2026-12-01 — F21 탐험·업적 전체 재계산

- 5분 체크는 유지하고 전체 재계산은 하루 1회, 서울 00:10

---

## 2026-12-01 — F26 inferred cycling 오분류 보정

- inferred cycling만 대상이다. 사용자가 지정한 모드는 그대로 둔다
- driving과 맞닿지 않고, 구간 최고 속도와 앞뒤 창의 최고 속도가 모두 설정 미만일 때만 cycling을 남긴다. 아니면 driving으로 바꾸고 이웃 driving과 합친다
- 지도 설정 「자전거 오분류 보정」의 기본값은 바로 적용된다. 설정을 바꾸면 재분류를 다시 실행한다. 새 Track과 내 기록 다시 분류에 같이 적용된다

---

## 2026-12-07 — F28 Visit duration 재계산

- `started_at`/`ended_at`이 바뀌면 `duration`(분)을 다시 계산한다
- `visits:recalculate_duration` rake(DRY_RUN 기본)로 불일치 행을 고친다
- Track bulk/daily rebuild는 시계를 건드리지 않고 duration만 보정한다

---

## 2026-12-07 — F29 Visit soft-delete 유지

- Create가 soft-delete/declined tombstone을 자동 부활시키지 않는다
- DwellSweep이 Persister와 같은 앵커(tombstone 포함)로 재제안을 막는다
- batch Create는 tombstone 충돌을 `duplicate`로 보고하고 숨긴 행을 돌려주지 않는다

---

## 2026-12-07 — F30 Visit 사용자 시각 잠금

- 수정 레이어 Save가 `started_at`/`ended_at`을 서버에 저장한다
- `times_locked`로 감지·`machine_detected`·ManualBoundary가 시계를 덮어쓰지 않는다
- 시각만 바꾸면 suggested를 confirmed로 바꾸지 않는다

---

## 2026-12-07 — F31 Visit 수정 레이어 액션 위치

- Delete·Confirm·Save를 Name 행 위(편집 패널 상단)로 옮긴다
- Name / Start time / End time / place search를 세로로 정렬한다

---

## 2026-12-08 — F32 Track 구간 항상 펼침

- 설정 → 모양 하단에 `timeline_expand_track_segments`(기본 OFF)
- ON이면 Track의 「모든 구간」 disclosure를 없애고 raw 세그먼트 목록을 바로 보여 준다
- 구간·탈것 콤보 글자를 타임라인 본문(~11.2px)에 맞춘다

---

## 2026-12-15 — F33 Place HTML 라벨 declutter

- Place 원(circle)은 겹쳐도 모두 유지한다
- Place 이름 HTML 라벨(`.map-html-label--places`)만 픽셀 박스가 겹치면 중요도 낮은 쪽을 가린다 (`visits_count` 내림차순, 동점이면 id 오름차순)
- 지도 이동·줌 시 라벨 배치를 다시 평가한다
- Place 원 호버 시 해당 라벨을 중요도와 무관하게 강제 표시하고 최상단에 올린다. leave 시 declutter 규칙으로 복귀
- 줌 게이트·클러스터는 추가하지 않음. Visits/Family `HtmlLabelManager`는 옵션 기본 off로 동작 유지

---

## 2026-12-15 — F34 Track 일자 rebuild API

- `POST /api/v1/tracks/rebuild_day?date=YYYY-MM-DD` (Bearer / `api_key`)
- 사용자 타임존의 해당 일자 Track만 `Tracks::RebuildDay`로 재생성 (Visit 유지)
- 잘못된 date → 400; 성공 → 202 + `job_id`

---

## 2026-12-09 — F19 orphan attach 가드 · F12 고아 필터 · F16 기존 장소만 추천

- **F19:** `attach_orphan_track_points` / `OrphanPointAttacher`가 visit 사이·`minutes_between_routes` 초과 갭으로 싱글톤을 붙이지 않음 → track `start_at`이 방문 너머로 늘어나지 않음
- **F12:** Points 목록에 `orphan` 필터 (visit_id·track_id 모두 nil)
- **F16:** `visit_suggestion_place_mode` — `all`(기본) / `named_places` / `existing_places_only`. Settings → Visit detection

---

## 문서 갱신 방법

새 커밋을 push한 뒤:

1. [FORK_CHANGES.md](./FORK_CHANGES.md) — 커밋·파일 단위 대조표 갱신
2. **이 문서 (HISTORY.md)** — 해당 날짜 섹션에 릴리즈 노트 항목 추가

```bash
# fork 이후 커밋 확인 (시간순)
git log --reverse --date=short --format='%ad %h %s' 7b877f9..HEAD

# 특정 커밋 상세
git show --stat <commit-hash>
```

---

*마지막 갱신: 2026-12-09 (F19 orphan 가드 · F12 고아 필터 · F16 기존 장소만)*
