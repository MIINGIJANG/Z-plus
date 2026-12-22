# Z+

[![Docs](https://img.shields.io/badge/Docs-GitHub_Pages-1d1d1f?style=flat-square&logo=github&logoColor=white)](https://miingijang.github.io/Z-plus/)
[![Tests](https://img.shields.io/github/actions/workflow/status/MIINGIJANG/Z-plus/test.yml?style=flat-square&label=tests)](https://github.com/MIINGIJANG/Z-plus/actions/workflows/test.yml)

Z+는 정해진 시각이 아니라 애플워치가 잠든 시점을 감지한 순간부터 목표 수면시간 N시간이 지나면 울리는 알람이에요. 손목 움직임으로 잠든 시각을 추정하는 모델과 이를 쓰는 watchOS 앱 초안이 들어 있어요. 실험실 데이터 31명으로 검증했을 때 잠든 시점 오차는 평균 9.5분이고, 집에서의 정확도와 워치 알람 전달은 아직 검증하지 못했어요.

**자세한 내용은 [프로젝트 개요 문서](docs/overview.md)를 참고하세요.**

<img src="docs/assets/demo-iphone.webp" width="300">

## 최신 개발 기록 (2026-12-22)

건강 앱 수면 기록과 자동 비교, 야간 기록 보존, 개인 입면 보정, 원시 센서 기록 및 워치 UI를 개선했어요. [자동 보정판 설치와 검증 안내](watch-app/WATCH-START.md)를 참고하세요. 실제 워치 진동과 밤새 수집은 아직 미검증이에요.

## 시작하기

> [!NOTE]
> 워치 앱은 초안이라 Mac의 Xcode 16 이상과 실제 애플워치가 필요해요. 위 화면은 합성 데이터로 만든 예시예요.

1. 저장소를 내려받으세요:

```bash
git clone https://github.com/MIINGIJANG/Z-plus.git
```

2. 판단 로직을 먼저 검사하세요:

```bash
cd Z-plus/watch-app/SleepOnsetCore
swift test --skip ReferenceTests.testRealSubjectsMatchPython
```

3. 포함된 Xcode 프로젝트를 여세요:

```bash
open Z-plus/watch-app/SleepAlarm.xcodeproj
```

팀, 번들 ID, App Group을 내 계정에 맞추는 방법은 [설치 및 검증 안내](watch-app/WATCH-START.md)를 참고하세요.

## 문서

연구 기록, 모델, 워치 앱 구조와 검증 범위는 [프로젝트 개요](docs/overview.md)에 정리돼 있어요.

## 버그 제보

문제를 발견하면 [GitHub 이슈](https://github.com/MIINGIJANG/Z-plus/issues)로 알려주세요. 어떤 단계에서 무엇을 했는지와 Xcode, watchOS 버전을 함께 적어주시면 빨리 고칠 수 있어요.

## 데이터 수집, 사용, 보관

Z+는 사용자의 정보를 서버로 모으지 않아요.

### 데이터를 쓰는 방식

로그인도, 서버도 없어요. 밤새 손목 움직임(가속도)을 워치 안에서 기록해 잠든 시점을 계산하고, 건강 앱의 수면 기록은 감지 결과와 비교하고 개인 보정값을 계산할 때만 읽어요. 최근 30밤의 요약은 워치 안에 남고, 원시 움직임 파일은 7일이 지나면 다음 기록 때 정리돼요.

### 개인정보 보호

움직임 기록과 건강 앱 데이터는 기기 밖으로 나가지 않아요. 모션 접근과 건강 앱 읽기 권한은 사용자가 허용했을 때만 쓰고, 앱을 지우면 기록도 함께 지워져요.

## 소개

잠든 시점을 감지한 순간부터 목표 수면시간이 지나면 울리는 애플워치 알람. Python(연구)과 Swift(SwiftUI, watchOS)로 만들었어요.

- 문서: [프로젝트 개요](docs/overview.md)
- 개발: 장민기 (min030415y11@icloud.com)
