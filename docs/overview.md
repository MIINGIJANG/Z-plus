# Z+ 프로젝트 개요

연구 기록, 모델, 애플워치 앱 구조, 검증 범위를 정리한 문서예요. 처음 쓰는 방법은 [README](../README.md)를 보세요.

| 항목 | 내용 |
| --- | --- |
| Name | 장민기 |
| E-mail | min030415y11@icloud.com |

---

# Revision history

| Revision date <img width="10%"> | Version # <img width="10%"> | Description <img width="10%"> | Author <img width="10%"> |
| --- | --- | --- | --- |
| 2026년 12월 22일 화요일 <img height="50"> | v1.1 (자동 보정판) | 건강 앱 자동 비교 · 개인 입면 보정 · 원시 센서 기록 · 워치 UI 개선 | 장민기 |
| 2026년 12월 17일 목요일 <img height="50"> | v1.0 | 소스코드 공개 · 문서 정리 | 장민기 |

---

## 1. 프로젝트 개요

Z+는 정해진 시각이 아니라, 애플워치가 잠든 시점을 감지한 순간부터 목표 수면시간 N시간이 지나면 울리는 알람입니다. 손목 움직임으로 잠든 시점을 추정하는 모델과 이를 쓰는 watchOS 앱 초안으로 이루어져 있습니다. 목표 수면시간은 중간에 깨어 있던 시간도 포함합니다.

| 항목 | 내용 |
|------|------|
| 모델 | 로지스틱 회귀 (움직임 특징 4개), 계수는 `watch-app/model/model_motion.json` |
| 판단 로직 | 순수 Swift 패키지 `SleepOnsetCore` (파이썬 원본과 같은 계산) |
| 앱 | watchOS 앱 `SleepAlarm Watch App` + 컴플리케이션, Xcode 프로젝트 포함 (`SleepAlarm.xcodeproj`, 설치는 `watch-app/WATCH-START.md`) |
| 학습·평가 데이터 | Sleep-Accel (PhysioNet, ODC-By 1.0) 31명, 저장소에는 넣지 않음 |
| 언어 | Python (연구), Swift (앱) |
| 테스트 | XCTest (`swift test`), 합성 밤 데이터 사용 |
| 상태 | 실험실 데이터로만 검증, 실기기 미검증 |

---

## 2. 폴더 구조

| 경로 | 내용 |
|------|------|
| `src/` | 연구 단계 전처리·모델 (`preprocess.py`, `model.py`) |
| `bidsleep/` | BIDSleep 입면 계산 참고 코드 |
| `results/model.json` | 프로토타입 모델 계수 |
| `watch-app/` | 워치 앱 초안, 설계 문서, 모델, 변환·검증 도구 (`watch-app/README.md`) |
| `watch-app/SleepOnsetCore/` | 판단 로직 Swift 패키지와 테스트 |
| `preview/`, `preview-v2/` | 웹 미리보기 (밤 데이터 JSON은 저장소에 없음) |
| `UPDATE.md` | 2026-12-15 수정 사항과 검증 범위 |
| `docs/` | 소개 페이지와 이미지 |

---

## 3. 만든 방법과 검증 범위

연구 기록은 아래 "이전 README"에, 워치 앱의 설계 변경과 제약 확인은 `watch-app/README.md`에, 2026-12-15 검증판 변경점은 `UPDATE.md`에 있습니다.

- 소개 이미지는 실제 사람의 수면 데이터가 아니라, 같은 계산 코드로 만든 합성 밤 데이터로 웹 미리보기를 재생해 만든 예시입니다.
- 집에서의 정확도와 워치 알람 전달은 미검증입니다. Xcode 환경에서 `swift test`와 watchOS 빌드, 실기기 확인이 필요합니다.

---

## 4. 이전 README (연구 기록)

정해진 시각이 아니라, 워치가 잠든 시점을 감지한 순간부터 목표 수면시간 N시간이 지나면 울리는 알람.

### 출처
- Walch 외 2019, SLEEP: https://pmc.ncbi.nlm.nih.gov/articles/PMC6930135
- 데이터 Sleep-Accel (PhysioNet, ODC-By 1.0): https://physionet.org/content/sleep-accel/1.0.0/ (AWS 공개 미러 physionet-open 에서 받음)
- 논문 코드: https://github.com/ojwalch/sleep_classifiers

### 실행
```
python3 -I src/preprocess.py <sleep-accel 폴더> <epoch 폴더>
python3 -I src/model.py <epoch 폴더> <결과 폴더>
```
필요: numpy, scipy, scikit-learn. 원본 데이터(2.2GB)는 여기 저장하지 않음.

### 로직 (실시간, 지난 데이터만 사용)
1. 30초마다 특징 6개: 최근 5·15분 움직임, 최근 10분 최대 움직임, 10분 정지 비율, 심박의 1시간 기준선 대비 하강, 10분 심박 흔들림
2. 로지스틱 회귀로 p(잠). 계수는 results/model.json (워치에 그대로 이식 가능)
3. p >= 0.5 가 6 epoch(3분) 연속이면 그 첫 epoch 을 잠든 시각으로 (소급)
4. 알람 = 잠든 시각 + N시간

### 결과 (31명, 피험자 단위 교차검증, 감지 규칙도 훈련 피험자로만 고름)
- 잠든 시점(첫 수면 epoch) 오차: 평균 9.4분, 중앙 8분, 10분 이내 68%, 20분 이내 97%(30/31), 최대 37.5분
- 감지 확정 지연: 중앙 3분
- 30초 단위 잠/깸 AUC 0.78 (논문 0.82~0.88, 논문은 앞뒤 데이터를 모두 봄)
- 손목 정지 규칙(움직임만): 평균 8.3분이지만 약 6분 일찍 판단, 20분 이내 87%
- 6시간 알람이면 실제 잠은 평균 345분(밤중 깸 포함)
- 자세한 수치: results/results.json

### 한계
- 실험실 데이터(건강한 성인 31명, 불 끈 시각 고정)로만 검증. 실제 워치·집 환경 미검증
- 움직임 수치는 논문 계산법의 근사
- 깬 시간을 빼고 세는 모드는 오차가 커서(약 45분) 미채택

### 미리보기
preview/index.html + preview/demo.json (artifact 로 게시)

### 워치 앱 초안 (2026-12-14)
watch-app/README.md 참고: 애플 제약 확인 결과, 바뀐 설계(30분 알람 창), 움직임 전용 재학습 모델, Swift 코드.

### GitHub 소스 구성

watchOS 앱, 핵심 Swift 패키지, 합성 테스트 예제, 모델 계수, 데이터 처리 스크립트를 포함합니다. 참가자별 수면 데이터와 이를 담은 미리보기용 JSON, 일부 상세 평가 파일은 포함하지 않았습니다. 웹 미리보기의 JSON은 별도로 생성해야 합니다.

실측 테스트 픽스처가 없는 경우 `watch-app/SleepOnsetCore`에서 `swift test --skip ReferenceTests.testRealSubjectsMatchPython`으로 나머지 테스트를 실행할 수 있습니다. 실측 비교에는 위 데이터 출처와 `watch-app/tools`의 생성 절차를 참고하세요.
