# Fork 변경 카탈로그 (FORK_CHANGES)

이 문서는 **ukits/dawarich가 upstream(Freika/dawarich) 대비 유지하는 기능·정책**의 장기 카탈로그다.

- **의도(무엇을/왜)** 가 1급 정보다. 커밋 해시는 참고용이며, upstream 동기화 때마다 cherry-pick 대상이 아니다.
- upstream이 올라갈 때마다 [docs/upstream-sync/PROCESS.md](docs/upstream-sync/PROCESS.md)에 따라 이 목록을 **기능 단위로 재검토**하고, 결과는 **사이클 로그에 누적**한다.
- 시간순 서술·사용자 관점 릴리즈 노트는 [HISTORY.md](HISTORY.md)를 본다.

| 문서 | 역할 |
|------|------|
| **이 파일** | 살아있는 기능 목록 (ID 고정, 상태·이력 갱신) |
| [PROCESS.md](docs/upstream-sync/PROCESS.md) | 반복 사용 동기화 절차 |
| [cycles/](docs/upstream-sync/cycles/) | 사이클별 분석·결정·진행 로그 (이력 축적) |
| [HISTORY.md](HISTORY.md) | 날짜별 서술형 변경 히스토리 |

---

## 메타

| 항목 | 값 |
|------|-----|
| 최초 fork 기준 | `7b877f9` — upstream **1.9.2** (2026-06-25) |
| 작성자 | BYUN, SungUk |
| 현재 기능 베이스 | `sync/1.14.0` @ `9ffd211` — upstream **1.14.0** 위 이식 (참고) |
| 작업 중 베이스 | `sync/1.22.0` — upstream **1.22.0** (`0ac68e183`) |
| 최근 닫힌 사이클 | [2026-08 · 1.9.2 → 1.14.0](docs/upstream-sync/cycles/2026-08-1.9.2-to-1.14.0.md) |
| 열린 동기화 사이클 | [2026-11 · 1.14.0 → 1.22.0](docs/upstream-sync/cycles/2026-11-1.14.0-to-1.22.0.md) |

### 상태 값

origin이 버전업될 때 기능마다 하나만 고른다. 표의 「배포본」은 **우리 수정이 그 버전 배포에 들어갔는지**다.

| 상태 | 배포본 | 판단 |
|------|--------|------|
| `유지 중` | 직전 포크에 있음 | 새 기능. 다음 버전업 전까지 그대로 둔다 |
| `판단 대기` | 아직 모름 | 이번 버전업에서 아래 넷 중 하나로 정하기 전 |
| `그대로 반영` | 있음 | 의도를 바꾸지 않고 새 버전에 넣었다 |
| `고쳐 반영` | 있음 | 새 버전 구조에 맞게 고쳐 넣었다 |
| `업스트림에 맡김` | 없음 | 우리 수정은 넣지 않았다. 그 버전 업스트림 기능이 대신한다. `@버전`을 같이 적는다. 동작이 완전히 같지 않을 수 있으니 검증한다 |
| `포기` | 없음 | 우리 수정을 넣지 않았다. 대신할 업스트림 기능도 없다 |
| `미룸` | 없음 | 이번 버전에서는 정하지 않았다 |

예전 사이클 로그의 영어는 이렇게 읽는다. `live` 유지 중, `pending` 판단 대기, `ported` 그대로 반영, `adapted` 고쳐 반영, `superseded` 업스트림에 맡김, `dropped` 포기, `defer` 미룸.

새 fork 기능을 넣을 때: 아래 표에 **새 ID** 행을 추가하고 `유지 중`으로 둔다.
동기화 사이클을 열면 해당 기능들을 `판단 대기`로 두고, 끝나면 `그대로 반영` / `고쳐 반영` / `포기` / `업스트림에 맡김`으로 갱신한다. 이번엔 정하지 않으면 `미룸`이다.

---

## 기능 목록

ID는 바꾸지 않는다. 포기하거나 업스트림에 맡겨도 행은 남기고 상태만 바꾼다.
「원본 커밋」은 최초 fork 구현 참고, 「이식 커밋」은 `sync/1.14.0` 기준이다.

### 개발 환경

| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F01 | Dev Container · Ruby · vendor | 로컬/컨테이너에서 빌드·실행 가능하게 | `미룸` | `.devcontainer/`, `.ruby-version`, `vendor/` | `7b917e0`… / — |

### 지도 · Timeline · Route UI

| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F02 | Point 크기 설정 | 지도 포인트 반경을 설정으로 조절 | `고쳐 반영` | `maps_maplibre` MVT / settings | `07b4fbd` / `849bd45` → 1.22: 0457290c9 |
| F24 | Place / Visit 마커 크기 | 설정 이름은 Place / Visit Size. `place_radius`(2–12px, 기본 10)가 Place 원과 Visit 원을 같이 조절한다. 원 아래 명칭은 반지름 1px 감소마다 원에 0.5px 다가가고, 1px 증가마다 0.5px 멀어진다 | `유지 중` | settings panel, `PlacesLayer`, `VisitsLayer` | — / — |
| F03 | Timeline 1열 레이아웃 | ≥1024px에서도 Timeline 1열 | `고쳐 반영` | timeline CSS / panel | `7fe3789` / `358c003` → 1.22: 0d8e7887b |
| F04 | Timeline 달력 padding | 달력 여백 | `고쳐 반영` | timeline calendar styles | `b2fedf0` / (F03 묶음) → 1.22: 0d8e7887b |
| F05 | 시간 표시 `YYYY-MM-DD hh:mm:ss` | 일시 포맷 통일 | `업스트림에 맡김` @1.18.0 | Settings date/time prefs | `38443a4`… / — (검증) |
| F06 | 달력 일요일 시작 | week start = Sunday | `업스트림에 맡김` @1.18.0 | Settings `first_day_of_week` | `050850e` / — (검증) |
| F07 | Route 구간 시작·끝 시간 | 구간 열에 시각 표시 | `그대로 반영` | tracks/segments views·helpers | `108ac89` / `639724a` → 1.22: 6b1c59f32 |
| F32 | Track 구간 항상 펼침 | 설정 `timeline_expand_track_segments`(기본 false). ON이면 「모든 구간」 disclosure 없이 raw 세그먼트를 펼치고, 구간·탈것 글자를 ~11.2px로 맞춤. Appearance 맨 하단 | `유지 중` | `_settings_panel`, `_list.html.erb`, `SafeSettings`, timeline CSS, settings JS | — / — |

### Places

| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F08 | Places 정렬·visits 수 | 최신순 + 방문 횟수 | `업스트림에 맡김` @1.19.0 | Places list | `1f5d8ae` / — (검증) |
| F09 | Edit Place 삭제 버튼 | 편집 UI에서 삭제 | `업스트림에 맡김` @1.19.0 | map place editor | `d93f8dd` / — (검증) |
| F10 | Places 일괄삭제·검색·Last Visited | 목록 관리 강화 | `업스트림에 맡김` @1.19.0 | places index bulk | `7492f10` / — (검증) |
| F33 | Place HTML 라벨 declutter | Place 원은 모두 유지. `.map-html-label--places`만 박스 겹치면 `visits_count` 낮은 쪽을 가림(동점 시 id 오름차순). 팬/줌 재평가. 원 호버 시 해당 라벨 강제 표시·최상단. 줌 게이트·클러스터 없음 | `유지 중` | `HtmlLabelManager`, `PlacesLayer`, `layer_manager`, `data_loader` | — / — |
| F34 | Track 일자 rebuild API | `POST /api/v1/tracks/rebuild_day?date=YYYY-MM-DD`. 사용자 타임존 하루분만 `Tracks::RebuildDay`→`ParallelGeneratorJob`(:bulk). Visit 유지. Bearer/api_key + write | `유지 중` | `Api::V1::TracksController#rebuild_day`, `Tracks::RebuildDay` | — / — |

### Points · Tools (선택 UI)



| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F11 | Tools Delete에 선택 기간 표시 | 삭제 전 구간 확인 | `고쳐 반영` | selected_points_layer, tools UI | `56adc8e` / `6b1e381` → 1.22: 6f4fd06da |
| F12 | Points 목록 컬럼·필터 | ID / Visit·Track / 고도 / 필터. 추가: `orphan` 체크박스로 visit_id·track_id 모두 nil인 고아 Point만 | `고쳐 반영` | `points#index`, `_point` | `e9111da` / `a2c21d5` → 1.22: c94befc3e |

### Visits · Track (핵심 도메인)

| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F13 | Track별 Visit 추천 카드 | 선택 Points를 Track 단위로 분리 추천 | `고쳐 반영` | area selection + 1.21 visit draft | `3c60668` / `44fb32e` → 1.22: 6f4fd06da |
| F14 | Select Area 좌표 0 버그 수정 | 선택 영역 Visit 생성 시 lat/lon 정상 | `업스트림에 맡김` @1.21.0 | `pointsToVisitDraft` | `2428b3e` / — (검증) |
| F15 | Visit Card Place ID 표시 | 카드에 place id. 1.22 추가 수정: `Place #%{id}`를 따옴표로 감싸 YAML `#` 주석으로 id가 잘리지 않게 한다 | `고쳐 반영` | `visit_card.js`, timeline visit row, `config/locales` `*.place_id`, `spec/regressions/place_id_locale_interpolation_spec.rb` | `b62179f` / `a5898f1` → 1.22: 2e015dfd7, `8acef9090` |
| F16 | Place 이름 매칭 (수동 Create) | 50m 내 **동명** Place 재사용, 없으면 생성. 추가: `visit_suggestion_place_mode` — `all`(기본·Unknown 포함) / `named_places`(기존+reverse-geocode Suggested) / `existing_places_only`(기존 Place만) | `고쳐 반영` | `visits/create.rb`, `visits/place_finder.rb`, `detection/place_attributor.rb`, `detection/runner.rb`, `settings/visits` | `66fc9bb` / `c9c6eb6` → 1.22: eb3971e94 |
| F17 | 수동 Visit에 `visit_id` 할당 | 시간 범위 Point에 visit_id | `그대로 반영` | `visits/create.rb` | `5b9eb1c` / `612afb1` → 1.22: eb3971e94 |
| F18 | Visit SideEffects (velocity) | 생성 시 velocity 0, 삭제 시 복원 + Track/Stats 재계산. 1.22 릴리즈 수정: Visit이 들어오면 이전 Visit부터 다음 Visit까지 Track을 재계산한다. 타임라인 Select 옆 Regenerate Tracks는 사용자 타임존의 그 날 Track만 지우고 다시 만들며 방문은 남긴다 | `포기` @1.22.0 (velocity 미이식. 범위 재계산은 릴리즈 수정) | Visit callbacks, `Tracks::RebuildAroundVisit` | `70e7bb0`… / `9ffd211` → 1.22: `358349cbc` |
| F19 | Track에서 Visit Point 제외 | 방문과 Track이 `Locations::DwellBoundary` 한 경계. 거리는 하버사인(6371km). R은 Place `visit_radius`, 반경 없는 Place는 50m, 장소 없는 체류는 사용자 `visit_radius_meters`(기본 100). accuracy가 없거나 0 이하면 판정에서 빼며, 0 초과 30m 미만만 경계를 정한다. 빠른 이동은 1m/s와 5m, 느린 도보는 0.3m/s·한 걸음 2m·3걸음·누적 20m·간격 60초. 빠른 이탈은 60초 동안 5m 이상 멀어져야 하고, 2R 안 이웃이 10m 넘게 더 가까우면 그 장소 경계가 아니다. 튐(accuracy 30m 이상·중심 40m 초과)은 방문 중심(정확도 25m 이하 3점 중앙값, 아니면 Place)으로 `lonlat`만 옮기고 원본은 `raw_data.geometry.coordinates`에 둔다. Visit을 지우면 그 좌표로 되돌린다. 체류 5분 이하는 Track. 자정은 사용자 타임존. confirmed 경계는 유지하고 그 밖은 Track. 방문 시각이 바뀌면 시간창에 맞춰 `visit_id`를 다시 붙인다. **orphan attach:** 싱글톤을 가장 가까운 segment에 붙일 때 사이에 visit이 있거나 `minutes_between_routes` 초과면 거부하고 `track_id` nil로 둔다(1-point track 없음) | `고쳐 반영` | `Locations::DwellBoundary`, `Tracks::StationaryStops`, `Visits::Detection::DwellSweep`, `Tracks::Segmentation`, `Tracks::OrphanPointAttacher` | `17c7422` / — |
| F22 | Timeline 의 Visit 종료시간 표시 | 시작 시각 아래 종료 시각. `.visit-status-dot`은 행 위·아래 같은 여백의 세로 막대(`--tl-dot-y`·`--tl-dot-bottom` 각 0.45rem, `.visit-row` padding-top 0.42rem). place id는 `#id`만, 종료 시각은 `oklch(var(--bc) / 0.4)`와 앞의 `- ` | `유지 중` | `map/timeline_feeds/_visit_entry.html.erb`, `maps_maplibre_timeline_feed.css` | — / `4a6c91962` + 본 커밋 |
| F23 | Timeline에서 추천 Visit 확정 | suggested 이름 뒤에 주황 점(`.visit-name-dot`, 4px, `#f59e0b`). confirmed에는 점이 없다. 수정 레이어에서 Delete 왼쪽 Confirm이 그 Visit을 confirmed로 바꾼다. 달력은 suggested가 있는 날 칸 우측 상단 `.suggestion-dot`. Select 일괄 확정은 선택된 Visit을 모두 confirmed로 바꾼다 | `유지 중` | `_visit_entry`, `_selection_bar`, `_calendar`, `timeline_feed_controller.js`, `maps_maplibre_timeline_feed.css` | — / — |
| F25 | Visit 수정 레이어 | Attached place·Create New Visit의 Place 라벨과 그 아래 구분선 없음. 후보 글자·설명은 visit-row와 같음. 저장된 Place는 `Place #id · 거리m · 방문 수 visits`. 지오코딩 후보는 그 형식 아님. 이름 위 Start time 다음 줄에 End time. 둘 다 `datetime-local` `step=1`, 값 `YYYY-MM-DDTHH:mm:ss`. 입력은 지도 포인트 프리뷰 + **Save 시 서버 방문 시각 반영**(F30) | `유지 중` | `visit_place_search.js`, `visit_time_preview.js`, `visit_editor_controller.js`, `places/user_search.rb`, `_visit_entry`, `_visit_creation_modal`, `maplibre_controller.js` | — / — |
| F28 | Visit duration 재계산 | `started_at`/`ended_at` 변경 시 `duration`(분) 항상 재계산. 불일치 백필 rake(`visits:recalculate_duration`, DRY_RUN). Track bulk/daily rebuild(`ParallelGenerator`)에서도 시계는 유지하고 창 안 Visit의 duration만 보정 | `유지 중` | `Visit`, `Visits::DurationRecalculator`, `lib/tasks/visits_duration.rake`, `Tracks::ParallelGenerator` | — / — |
| F29 | Visit soft-delete 유지 | 사용자 삭제 tombstone은 수동 복원 전 자동 복원·동일 구간 재생성 금지. `Visits::Create` 자동 revive 제거. `DwellSweep` 락에 Persister와 같은 non-`machine_detected` 앵커(tombstone 포함) | `유지 중` | `visits/create`, `detection/dwell_sweep` | — / — |
| F30 | Visit 사용자 시각 잠금 | 수정 레이어·API로 바꾼 시각 유지. `times_locked`면 감지/`machine_detected`에서 제외·ManualBoundary 락. 시각만 변경 시 confirmed로 바꾸지 않음. 상태는 사용자 지정 유지 | `유지 중` | `_visit_entry`, `visit_editor_controller`, `Visit`, controllers, Persister/`machine_detected` | — / — |
| F31 | Visit 수정 레이어 액션 위치 | Delete·Confirm·Save를 Name 행 위(패널 상단)에 둔다. Name → Start → End → place search를 세로 스택으로 맞춘다 | `유지 중` | `_visit_entry`, `maps_maplibre_timeline_feed.css` | — / — |
| F26 | inferred cycling 오분류 보정 | SegmentAssembler 결과에서 inferred cycling만 본다. 사용자가 지정한 모드는 유지. 같은 Track에서 driving과 맞닿지 않고, 구간 최고 속도가 설정 미만이고, 앞뒤 거리 창의 최고 속도도 설정 미만일 때만 cycling을 남긴다. 하나라도 아니면 driving으로 바꾸고 이웃 driving과 합친다. 속도는 하버사인(6371km). accuracy 30m 이상·없거나 0 이하는 최고 속도에서 뺀다. 지도 설정의 사용자별 기본값은 바로 적용되고, 새 Track 계산과 기록 재분류에 같이 탄다 | `유지 중` | `TransportationModes::CyclingCorrection`, 지도 설정 Transportation Mode Detection | — / — |

### 탐험 · 업적

| ID | 제목 | 의도 | 상태 | 주요 경로 (힌트) | 원본 / 이식 |
|----|------|------|------|------------------|-------------|
| F21 | 탐험·업적 전체 재계산 주기 | 5분 체크는 유지하고 전체 재계산은 하루 1회, 서울 00:10 | `유지 중` | `Exploration::State`, `Exploration::Schedule`, `Achievements::CollectionSchedule`, `config/schedule.yml` | — / — |

### 도메인 메모 (F16–F19)

수동 Visit과 Track이 한 세트로 동작하도록 묶인 정책이다.

- **1.14.0 사이클:** `F16 → F17 → F19`를 가져왔다. **F18은 미룸** (velocity는 그때 버리지 않았다. F19만으로 Track 분리를 쓰며 필요성을 다시 보았다).
- UI 의존 `F13`은 Create 계약(F16/F17) + F14 좌표 인프라 이후 반영이 끝났다.
- **1.22.0 사이클:** `F14`는 1.21에 업스트림에 맡김. `F19`는 1.22의 `StationaryStops` 위에 공용 `Locations::DwellBoundary`를 얹어 방문·Track 경계를 같게 맞춘다. confirmed 방문의 시각은 재계산이 바꾸지 않고, 그 밖 정지는 Track에 붙인다. 두 수동 방문 사이 포인트는 Track 하나다. `BOUNDARY_DIFF=1` 은 판정과의 차이만 출력한다. `F16`·`F13`은 고쳐 반영, `F17`은 그대로 반영. `F18`의 velocity는 **포기**. Visit이 들어오면 이전 Visit부터 다음 Visit까지 Track 재계산은 F18의 1.22 릴리즈 수정.

핵심 파일(1.14 sync 기준):

- `app/services/visits/create.rb`
- `app/services/visits/place_finder.rb`
- `app/services/tracks/segmentation.rb`
- `app/services/tracks/rebuild_around_visit.rb` (F18)
- `app/javascript/maps_maplibre/…` (Select Area · VisitCard)

---

## 카탈로그 갱신 규칙

### fork에 새 기능을 넣을 때

1. 새 ID 행 추가 (`F20`…), 상태 `유지 중`
2. [HISTORY.md](HISTORY.md)에 날짜 섹션 한 블록
3. 커밋 메시지에 `Fxx`를 넣으면 추적이 쉽다

### upstream sync 사이클을 열 때

1. [PROCESS.md](docs/upstream-sync/PROCESS.md)의 「사이클 시작」
2. `docs/upstream-sync/cycles/<주기>.md` 파일 생성
3. 이 카탈로그에서 유지할 기능을 `판단 대기`로 표시
4. 기능 단위로 리뷰 → 사이클 로그에 결정 기록 → 상태 갱신

### 기능을 버릴 때

- 행 삭제 금지. 상태 `포기` 또는 `업스트림에 맡김`, 사이클 로그에 이유 남김.

```bash
# 참고: 최초 fork 이후 커밋 (히스토리 조사용)
git log --oneline 7b877f9..master

git show --stat <commit-hash>
```
