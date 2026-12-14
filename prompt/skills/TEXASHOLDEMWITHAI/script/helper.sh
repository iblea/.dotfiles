#!/usr/bin/env bash
# 판 진행 중 계산: 내 핸드(+보드) → 족보, 보드 분류, 핸드 등급 (SKILL.md 규칙)
# 사용법: helper.sh <내 핸드 2장> [보드 3~5장]   예) helper.sh As Kd Jh 7h 2c
#         helper.sh -f <2ptxt 응답 파일>          예) helper.sh -f "$F"
command -v python3 > /dev/null || { echo "오류: python3 없음 (helper.sh 사용 불가)" >&2; exit 127; }
exec python3 "$(dirname "$0")/holdem_eval.py" helper "$@"
