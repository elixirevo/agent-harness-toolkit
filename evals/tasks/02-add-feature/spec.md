`slugify.py`의 `slugify(text)`를 구현하라. 규칙:

1. 소문자로 변환
2. `[a-z0-9]` 이외의 문자 연속 구간은 하이픈 하나(`-`)로 치환
3. 앞뒤 하이픈 제거

`test_slugify.py`가 정답 스펙이다 — 수정 금지. `python3 -m unittest -q`
(= `make check`)가 통과하면 완료다.
