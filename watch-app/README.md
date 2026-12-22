> [자동 보정판 설치와 검증 안내](WATCH-START.md)를 먼저 참고하세요. 아래는 이전 버전의 개발 기록입니다.

> 2026-12-15 수정 사항과 검증 범위는 상위 폴더의 UPDATE.md를 우선 참고하세요. 아래는 초기 설계 기록입니다.

# 잠든 뒤 N시간 알람: 애플워치 앱 초안

워치가 잠든 시점을 감지하고 "잠든 시각 + N시간"에 진동 알람을 울리는 watchOS 앱의 코드 초안과 설계 문서. (2026-12-14)

## 요약
- **판단 로직**(`SleepOnsetCore`): 순수 Swift 패키지. 파이썬 원본과 같은 계산을 한 줄씩 옮겼고, 파이썬 판으로 31명 전원 결과가 같음을 확인. Swift 자체 빌드·테스트는 이 환경(리눅스)에 Swift가 없어 못 돌림 → Mac에서 `swift test` 필요.
- **앱**(`SleepAlarm Watch App`, `SleepAlarmComplication`): 화면 3개, 백그라운드 기록·확인, 스마트 알람 세션, 컴플리케이션. 기기·Xcode 미검증 초안.
- **설계 변경**: 애플 문서상 스마트 알람은 밤중에 다시 예약할 수 없음. 그래서 "30분 창을 미리 잡고, 창 안에서 정확한 시각에 울리는" 방식으로 바꿈.

## 1. 애플 공식 문서로 확인한 제약

| 항목 | 문서 내용 | 설계에 준 영향 |
|---|---|---|
| CMSensorRecorder 기록 | 50 Hz, 한 번 호출에 최대 12시간(43,200초), 앱이 멈추거나 꺼져도 기록 | 시작 때 창 끝까지 기록 요청. N이 11시간 넘으면 12시간 한도에 걸림 |
| 데이터 보존·조회 | 최대 3일 보관, 한 번 조회 범위 12시간 이하, 새 샘플은 최대 3분 늦게 보임, 빈 구간은 데이터 없음 | 15분 조각으로 읽고, 마지막 샘플부터 다시 읽음 |
| 권한 | Info.plist `NSMotionUsageDescription` 없으면 앱이 죽음 | project.yml 에 넣음 |
| 백그라운드 새로고침 | 한 번에 하나만 예약. 활성 워치 페이스에 컴플리케이션이 있으면 시간당 4회 안전. 1회 CPU 4초(실제 15초 안) | 15분 간격, 다음 예약을 먼저 하고 계산, 약 2초마다 처리 중단 여부 확인. 컴플리케이션 포함 |
| 스마트 알람 세션 | 백그라운드 실행, 30분 한도, 36시간 안 예약, **한 번에 하나** | 창 길이 30분 |
| 예약·취소 시점 | `start(at:)` 와 예약된 세션의 `invalidate()` 는 **앱이 active(화면에 떠 있음)일 때만**. 백그라운드에서는 `mustBeActiveToStartOrSchedule` | **밤중 재예약 불가** → 설계 변경 (아래 2) |
| 알람 울리기 | 세션 안에서 `notifyUser` 를 꼭 불러야 함. 안 부르면 시스템이 경고하고 앞으로 세션을 끌지 묻는다. 앱이 꺼져 있으면 시스템 알람 화면이 뜸. 반복 간격 0~60초 | 창 끝 1분 전, 세션 만료 직전에 무조건 울림. 진동 점점 세게 |
| 기타 | 사용자가 백그라운드 새로고침을 끄면 `barDisabled`, CPU 많이 쓰면 `exceededResourceLimits` | 세션 안 계산을 시작 시 약 2초간 조회 후 목표 시각에 타이머 실행 |

애플 포럼 DTS 답변(2025): 앱이 active 일 때만 세션 시작·예약, 하나만 예약은 "의도된 동작". 대안으로 iOS 26 AlarmKit(아이폰 알람을 워치로 전달)을 언급.

출처: [CMSensorRecorder](https://developer.apple.com/documentation/coremotion/cmsensorrecorder), [recordAccelerometer(forDuration:)](https://developer.apple.com/documentation/coremotion/cmsensorrecorder/recordaccelerometer(forduration:)), [accelerometerData(from:to:)](https://developer.apple.com/documentation/coremotion/cmsensorrecorder/accelerometerdata(from:to:)), [Using extended runtime sessions](https://developer.apple.com/documentation/watchkit/using-extended-runtime-sessions), [start(at:)](https://developer.apple.com/documentation/watchkit/wkextendedruntimesession/start(at:)), [notifyUser](https://developer.apple.com/documentation/watchkit/wkextendedruntimesession/notifyuser(haptictype:repeathandler:)), [WKExtendedRuntimeSessionErrorCode](https://developer.apple.com/documentation/watchkit/wkextendedruntimesessionerrorcode), [Keeping your complications up to date](https://developer.apple.com/documentation/clockkit/keeping-your-complications-up-to-date), [포럼 답변](https://developer.apple.com/forums/thread/794730)

## 2. 흐름 (바뀐 설계)

```
[시작 버튼, 앱 화면 켜짐]  ← 예약은 여기서만 가능
  1) 가속도 기록 시작 (창 끝 + 10분까지, 최대 12시간)
  2) 30분 알람 창 예약: [시작 + N + (예상 잠드는 시간 − 15분), 그 + 30분]
     예상 잠드는 시간 = 지난 14밤 중앙값, 없으면 22분 (실험실 감지 중앙값)
     최대 기상 시각이 있으면 창 끝이 그 시각을 넘지 않게 당김
  3) 15분 뒤 백그라운드 새로고침 예약
[밤중, 약 15분마다]
  새 샘플 읽기 → 잠든 시점 판단 → 찾으면 확인 중단 (컴플리케이션에 "잠듦 23:41")
[알람 창 30분, 앱이 백그라운드에서 계속 실행]
  남은 데이터 계산 → 울릴 시각 = 잠든 시각 + N
    창보다 이르면 창 시작에 (조금 늦게), 창보다 늦으면 창 끝 1분 전 (조금 일찍)
    잠든 시점 못 찾음 → 시작 + N 기준 (창 시작에)
    최대 기상 시각 → 무조건
  창 시작 때 데이터가 밀려 있으면 약 2초간 조회하고, 입면을 확인하지 못하면 기본 알람 적용
  진동: 약한 톡 → 방향 신호 → 알림 → 반복, 간격 6초 → 2초
[아침]
  잠든 시각·알람 이유 표시, 틀렸으면 고치기, 건강 앱 수면 기록과 비교
  고친 값(없으면 건강 앱, 없으면 감지값)이 다음 밤 창 위치에 반영 = 개인 보정 1차
```

창이 맞는 정도 (실험실 31명, 감지된 "시작 → 잠든 시각" 12~40분, 중앙 22.5분): 기본 창이면 29명은 정확한 시각, 2명은 0.5분·4분 일찍. 집에서는 잠드는 시간이 더 들쭉날쭉할 수 있어 기록이 쌓일수록 창이 맞춰지게 함.

1차 버전은 잠든 시점만 추적하고 밤중에 깬 시간도 N에 포함 (채널에서 정한 대로). "긴 깸만 빼기"는 나중 옵션.

### 비교해 볼 대안
- **로컬 알림**: 백그라운드에서도 다시 예약 가능해 시각은 정확하지만, 알람 화면이 아니라 알림 한 번이라 깨우기 약함. 창 밖으로 크게 벗어난 밤의 보조로 고려.
- **아이폰 AlarmKit (iOS 26)**: 워치가 잠든 시각을 아이폰으로 보내고 아이폰이 알람을 잡아 워치로 전달. 아이폰 앱이 필요하고, 아이폰이 백그라운드에서 알람을 다시 잡을 수 있는지는 미확인.

## 3. 모델 (움직임 전용으로 다시 학습)

CMSensorRecorder 로는 심박을 못 받아 움직임 특징 4개만 씀. 프로토타입 모델은 잠자리 전 2시간 데이터와 앞뒤를 다 보는 필터를 써서 워치에서 똑같이 계산할 수 없음 → 워치 방식 그대로 다시 학습.

- 데이터: Sleep-Accel (Walch 외 2019, PhysioNet, ODC-By 1.0) 31명, AWS 공개 미러에서 받음
- 워치와 같은 계산: 시작 버튼 이후 데이터만, 32 Hz 보간, 0.25~3 Hz 대역통과 한 방향, 30초 epoch
- 특징: 최근 5분·15분 평균 움직임, 최근 10분 최대 움직임, 최근 10분 정지 비율 → 로지스틱 회귀
- 규칙: 시작 후 5분 지나서, p(잠) ≥ 0.5 가 3분(6 epoch) 연속이면 그 첫 epoch 을 잠든 시각으로. 5분 대기는 막 누워 움직임 창이 덜 찼을 때 바로 "잠"으로 보는 오류(31명 중 4명)를 없앰

| 31명, 피험자 단위 교차검증 | 프로토타입 (심박 포함) | 워치용 (움직임만) |
|---|---|---|
| 잠든 시점 평균 오차 | 9.4분 | 9.5분 |
| 중앙 오차 | 8분 | 7.5분 |
| 10분 이내 / 20분 이내 | 68% / 97% | 65% / 97% |
| 가장 큰 오차 | 37.5분 | 24분 |
| 평균 치우침 | 3.7분 늦게 | 4.7분 늦게 |
| 확정까지 | 중앙 3분 | 중앙 3분 |

계수: `model/model_motion.json`, 자세한 수치: `model/eval.json`

### 같은 결과인지 확인
- `tools/reference_stream.py`: Swift 코드를 한 줄씩 옮긴 파이썬 판 (샘플을 하나씩 넣는 방식, 상태 저장·복원)
- `tools/verify_stream.py`: 31명 전원 원시 가속도를 무작위 크기 조각으로 넣고 조각마다 JSON 저장·복원 → 학습 코드와 비교. **잠든 시점 31/31 일치, 활동량 차이 최대 3e-14, 확률 차이 최대 1e-15** (`model/verify_stream_result.txt`)
- Swift 테스트(`SleepOnsetCore/Tests`): 합성 40분 밤(빈 구간·중복 샘플 포함)과 실제 피험자 3명 기대값을 파이썬이 만든 JSON 과 비교, 조각 저장·복원, 알람 창 규칙 6개. **Mac 에서 아직 안 돌림.**

## 4. 폴더

```
watch-app/
  README.md                     이 문서
  project.yml                   XcodeGen 설정
  SleepOnsetCore/               판단 로직 (순수 Swift 패키지)
    Sources/SleepOnsetCore/
      ModelParameters.swift     모델·필터 계수 (자동 생성)
      ActivityCounter.swift     가속도 → 30초 활동량 (스트리밍, Codable)
      OnsetDetector.swift       특징·확률·잠든 시점
      NightEngine.swift         하룻밤 상태 묶음
      AlarmPlanner.swift        알람 창·울릴 시각 규칙
    Tests/SleepOnsetCoreTests/  XCTest + Fixtures(JSON)
  SleepAlarm Watch App/         워치 앱
    SleepAlarmApp.swift         진입점, 화면 전환
    AppDelegate.swift           백그라운드 새로고침, 예약 세션 깨움 처리
    NightController.swift       시작·취소·15분 확인·알람 창·진동
    NightStore.swift            저장 (JSON 파일), 지난 기록, 컴플리케이션 공유값
    SensorRecording.swift       CMSensorRecorder 래퍼
    SleepHealthComparer.swift   건강 앱 수면 기록 비교 (개인 보정 자리)
    Views/                      시작·밤중·아침 화면
  SleepAlarmComplication/       WidgetKit 컴플리케이션
  model/                        학습 결과·평가·검증 기록
  tools/                        학습(build_model.py), 파이썬 판, 검증, Swift 계수 생성(gen_swift.py)
```

## 5. Xcode 에서 열기

1. 판단 로직 먼저: `cd watch-app/SleepOnsetCore && swift test`
2. 앱 프로젝트 만들기 (둘 중 하나)
   - XcodeGen: `brew install xcodegen && cd watch-app && xcodegen` → `SleepAlarm.xcodeproj`
   - 직접: Xcode 16 이상에서 watchOS App(워치 전용) 새로 만들기 → `SleepAlarm Watch App` 폴더 파일 넣기 → File > Add Package Dependencies > Add Local 로 `SleepOnsetCore` 추가 → Widget Extension 타깃을 만들고 `SleepAlarmComplication.swift` 넣기
3. Signing & Capabilities
   - Background Modes → Session Type: **Smart Alarm** (project.yml의 WKBackgroundModes에 alarm 지정)
   - HealthKit, App Groups (앱·컴플리케이션 둘 다). `group.com.example.sleepalarm` 을 만든 ID 로 바꾸기 (NightStore.swift, SleepAlarmComplication.swift, project.yml)
4. 실제 워치에 설치 (시뮬레이터는 가속도 기록·백그라운드 예산이 실제와 다름)

모델을 다시 학습했으면 `tools/gen_swift.py` 로 `ModelParameters.swift` 와 테스트 기대값을 다시 만든다.

## 6. 실제 워치에서 확인할 점
1. 빌드·`swift test` 통과 (이 초안은 컴파일 안 해 봄)
2. `CMSensorRecorder.isAccelerometerRecordingAvailable()` 가 지금 워치에서 true 인지, 밤새 기록이 빠짐없이 남는지 (빈 구간은 "잠" 연속을 끊음)
3. WidgetKit 컴플리케이션을 페이스에 올렸을 때 실제로 15분 안팎으로 깨어나는지 (문서는 ClockKit 기준), 하룻밤 확인 횟수(밤중 화면에 표시)
4. 새로고침 1회에 15분치(약 4.5만 샘플) 읽기·계산이 CPU 4초 안에 끝나는지
5. 알람 창에서 밤새 밀린 데이터(최대 수십만 샘플)를 30분 안에 따라잡는지, `exceededResourceLimits` 로 끊기지 않는지
6. 취소한 밤에 앱이 재시작돼 세션 참조를 잃은 경우, 세션 시작 때 `invalidate` 하면 시스템 경고가 뜨는지
7. 앱 화면이 꺼져 있을 때 `notifyUser` 가 시스템 알람 화면을 띄우는지, 진동 세기 단계가 체감되는지
8. 건강 앱 수면 기록이 아침에 워치 쪽에서 읽히는지
9. 실제 잠든 시각과 감지값 차이 (몇 밤 기록 후 아침 화면에서 고친 값과 비교)

## 7. 한계
- 실험실 데이터(건강한 성인 31명, 불 끄는 시각 고정)로만 학습·검증. 집·실제 워치 미검증
- 움직임 수치는 논문 계산법의 근사. 워치 가속도 범위·잡음이 데이터와 다르면 계수 재조정 필요
- 감지값이 실제보다 평균 약 5분 늦음 (울림도 그만큼 늦음). 필요하면 확정 후 평균 치우침만큼 당기는 보정 가능
- 창 밖으로 크게 벗어난 밤(평소보다 30분 넘게 늦게 잠듦)은 창 끝에 일찍 울림
- 앱은 Swift 6 엄격한 동시성 검사를 끄고(Swift 5 모드) 작성함
