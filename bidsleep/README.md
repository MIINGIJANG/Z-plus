# BIDSleep으로 가속도만 쓰는 잠든 시점 모델 다시 학습하기

BIDSleep(PhysioNet, ODC-By 1.0): 애플워치 가속도·심박 + Dreem 2 헤드밴드 30초 수면 단계, 47명·253밤(집).
이 클라우드 작업 환경에서는 physionet.org 접속이 막혀 있고 AWS 공개 미러에도 없어서, 데이터는 Mac에서 받아야 해요.

## Mac에서 돌리는 법
1. 데이터 받기(5.9GB, 풀면 27.9GB): https://www.physionet.org/content/bidsleep-dataset/get-zip/1.0.1/ → 압축 풀기
2. 터미널: `pip3 install numpy scipy scikit-learn pandas`
3. 터미널: `python3 bidsleep_onset.py <압축 푼 폴더>`
4. 생긴 `bidsleep_out/summary.txt` 와 `bidsleep_out/model_bid.json` 을 보내 주기

## 스크립트가 하는 일
- 워치 초안과 똑같은 방식으로 움직임 계산(32Hz, 0.25~3Hz 필터, 30초 epoch). 기록 시작(recStart, 미국 동부시간) 이전 데이터는 버림.
- 정답: 전문가 라벨(expert_label), 없으면 Dreem 자동 라벨. 첫 잠(N1·N2·N3·REM) epoch = 잠든 시점.
- 비교 3가지 (사람 단위 5겹 교차검증):
  - A: 지금 워치 초안 모델(Walch 실험실 31명 학습) 그대로
  - B: BIDSleep으로 다시 학습(같은 4특징)
  - C: B + 미세 움직임 2특징(0.1~0.6Hz 호흡 대역 세기, 2~8초 주기 규칙성)
- 알람 창 평가: 기본 22분 / 지난 밤들의 감지값 중앙값 / 지난 밤들의 실제값(아침에 고친 값) 중앙값
- 최종 모델은 B 또는 C(C가 평균 0.5분 넘게 좋을 때만)를 전체 데이터로 학습

## 확인한 것
- Walch 31밤을 BIDSleep과 같은 파일 형식(motion.csv, labels.mat, 동부시간 recStart)으로 바꿔 돌려 봄: 읽기·시간 맞춤 정상, A 모델 평균 8.5분(29밤, 워치 데이터 빈 곳 많은 2밤 제외).
- 실제 BIDSleep 파일은 아직 못 열어 봄. 열 이름·단위·recStart 형식이 다르면 summary.txt 의 '데이터 점검' 줄에 드러남.

## 한계
- 정답이 수면다원검사가 아니라 헤드밴드(Dreem 2) 기준.
