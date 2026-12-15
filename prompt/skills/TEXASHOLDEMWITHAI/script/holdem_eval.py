#!/usr/bin/env python3
"""헤즈업 홀덤 계산 도우미 (helper.sh / analysis.sh에서 호출)

helper   : 내 핸드 + 보드 → 족보, 보드 분류, 핸드 등급 (판 진행 중, 상대 패 없이)
analysis : 양쪽 핸드 + 보드 직접 입력 → 스트리트별 승률 (수동 계산)
control  : analysis.sh 전용. control JSON → 1p/2p 스트리트별 승률 (판 종료 후 복기)
"""
import json
import random
import re
import sys
import unicodedata
from collections import Counter
from itertools import combinations

RANKS = '23456789TJQKA'
SUITS = 'shdc'
DECK = [(r, s) for r in range(2, 15) for s in SUITS]
SUIT_ALIAS = {'♠': 's', '♥': 'h', '♦': 'd', '♣': 'c'}
CARD_RE = re.compile(r'(10|[2-9TJQKA])([SHDC♠♥♦♣])', re.I)
MC_SAMPLES = 100_000  # 프리플랍 승률 몬테카를로 횟수
BACKDOOR_MIX = 20     # 백도어 1개만 있는 패를 약함으로 칠 확률(%), 나머지는 공기

CATEGORY = ['하이카드', '원페어', '투페어', '트리플', '스트레이트',
            '플러시', '풀하우스', '포카드', '스트레이트 플러시']
STREET = {0: '프리플랍', 3: '플랍', 4: '턴', 5: '리버'}
WET, DRY = '로우·커넥티드', '하이카드·드라이'

HELPER_USAGE = """사용법: helper.sh <내 핸드 2장> [보드 3~5장]
        helper.sh -f <2ptxt 응답 파일>
  예) helper.sh As Kd Jh 7h 2c
      helper.sh -f "$F"
  출력: 족보([ ]는 내 카드), 보드만의 족보, 보드 분류, 핸드 등급(SKILL.md 규칙)
        등급 종류: 강함은 메이드 핸드/드로우, 중간은 페어/드로우"""

ANALYSIS_USAGE = """사용법: holdem_eval.py analysis <핸드 A 2장> <핸드 B 2장> [보드 3~5장]
  예) holdem_eval.py analysis AhKh QsQd Jh7h2c3s9d
  출력: 스트리트별 승률 (플랍 이후 전수 계산, 프리플랍은 몬테카를로 근사)
  판 종료 후 control 기반 복기는 analysis.sh"""

CONTROL_USAGE = """analysis.sh 전용: holdem_eval.py control <control JSON 파일> <changed seq>"""


# ---------- 카드 ----------
def rank_char(r):
    return RANKS[r - 2] if r >= 2 else 'A'  # 1 = 로우 A


def card_str(c):
    return rank_char(c[0]) + c[1]


def cards_str(cards):
    return ' '.join(card_str(c) for c in cards)


def parse_cards(text):
    """'As Kd', 'AsKd', '10h', 'A♠' 등 → [(14, 's'), (13, 'd')]"""
    s = re.sub(r'[\s,]+', '', text)
    cards, pos = [], 0
    while pos < len(s):
        m = CARD_RE.match(s, pos)
        if not m:
            raise ValueError(f'카드 형식 오류: {text!r} ({s[pos:]!r} 부분)')
        r, su = m.group(1).upper(), m.group(2)
        cards.append((10 if r == '10' else RANKS.index(r) + 2,
                      SUIT_ALIAS.get(su, su.lower())))
        pos = m.end()
    return cards


def validate(board, all_cards):
    if len(board) not in (0, 3, 4, 5):
        raise ValueError(f'보드는 0, 3, 4, 5장만 가능 (입력 {len(board)}장)')
    dup = [card_str(c) for c, n in Counter(all_cards).items() if n > 1]
    if dup:
        raise ValueError(f'중복 카드: {" ".join(dup)}')


def hand_notation(hand):
    """기준표 표기 (AKs, T9o, 77)"""
    (r1, s1), (r2, s2) = sorted(hand, reverse=True)
    if r1 == r2:
        return rank_char(r1) * 2
    return rank_char(r1) + rank_char(r2) + ('s' if s1 == s2 else 'o')


# ---------- 족보 ----------
def straight_high(ranks):
    """가장 높은 스트레이트의 탑 랭크 (없으면 0, A는 로우로도 계산)"""
    rs = sorted(set(ranks), reverse=True)
    if 14 in rs:
        rs.append(1)
    run = 1
    for a, b in zip(rs, rs[1:]):
        run = run + 1 if a - b == 1 else 1
        if run == 5:
            return b + 4
    return 0


def rank_key(cards):
    """카드 n장 중 최고 패 → 비교 가능한 튜플 (등급, 타이브레이커...)"""
    ranks = sorted([r for r, _ in cards], reverse=True)
    flush = ()
    suit, n = Counter(s for _, s in cards).most_common(1)[0]
    if n >= 5:
        fr = sorted([r for r, s in cards if s == suit], reverse=True)
        high = straight_high(fr)
        if high:
            return (8, high)
        flush = tuple(fr[:5])
    groups = sorted(Counter(ranks).items(), key=lambda kv: (kv[1], kv[0]), reverse=True)
    if groups[0][1] == 4:
        q = groups[0][0]
        return (7, q) + tuple([r for r in ranks if r != q][:1])
    trips = [r for r, c in groups if c == 3]
    pairs = [r for r, c in groups if c == 2]
    if trips and (len(trips) > 1 or pairs):
        return (6, trips[0], max(trips[1:] + pairs))
    if flush:
        return (5,) + flush
    high = straight_high(ranks)
    if high:
        return (4, high)
    if trips:
        return (3, trips[0]) + tuple([r for r in ranks if r != trips[0]][:2])
    if len(pairs) >= 2:
        p1, p2 = pairs[:2]
        return (2, p1, p2) + tuple([r for r in ranks if r != p1 and r != p2][:1])
    if pairs:
        return (1, pairs[0]) + tuple([r for r in ranks if r != pairs[0]][:3])
    return (0,) + tuple(ranks[:5])


def best_five(cards):
    """표시용 베스트 5장 (같은 랭크 묶음 먼저)"""
    best = list(max(combinations(cards, 5), key=rank_key)) if len(cards) > 5 else list(cards)
    cnt = Counter(r for r, _ in best)
    return sorted(best, key=lambda c: (cnt[c[0]], c[0]), reverse=True)


def describe(key):
    cat, rest = key[0], [rank_char(r) for r in key[1:]]
    name = CATEGORY[cat]
    if cat == 8 and key[1] == 14:
        return '로열 플러시'
    if cat in (4, 8):
        return f'{name} ({rest[0]} 하이)'
    if cat == 6:
        return f'{name} ({rest[0] * 3}-{rest[1] * 2})'
    if cat in (0, 5):
        return f'{name} ({"-".join(rest)})'
    made = {7: 1, 3: 1, 2: 2, 1: 1}[cat]
    kick = '-'.join(rest[made:])
    return f'{name} {", ".join(rest[:made])}' + (f' (키커 {kick})' if kick else '')


# ---------- 보드 분류 ----------
def classify_board(board):
    """SKILL.md 보드 분류 규칙 → (분류, 근거)
    해석 1: 페어드 보드는 다른 조건보다 우선해서 드라이 (문서의 '그 외(페어드 보드 포함)' 문구)
    해석 2: 연결 판정에서 A는 로우(1)로도 취급 (A-2-3도 연결)
    """
    ranks = [r for r, _ in board]
    if len(set(ranks)) < len(ranks):
        return DRY, '페어드 보드'
    if max(Counter(s for _, s in board).values()) >= 3:
        return WET, '같은 무늬 3장'
    rs = sorted(ranks)
    seq = [1] + rs if 14 in rs else rs
    for a, b, c in zip(seq, seq[1:], seq[2:]):
        if b - a <= 2 and c - b <= 2:
            return WET, f'세 장 연결 {rank_char(c)}-{rank_char(b)}-{rank_char(a)}'
    if rs[-1] <= 9 and any(b - a <= 2 for a, b in zip(rs, rs[1:])):
        return WET, '최고 카드 9 이하 + 두 장 연결'
    return DRY, '젖은 보드 조건 해당 없음'


# ---------- 핸드 등급 ----------
GRADES = ['공기', '약함', '중간', '강함']
WINDOWS = [set(range(lo, lo + 5)) for lo in range(1, 11)]  # 스트레이트 구간 A(1)-5 ... T-A


def with_low_ace(ranks):
    s = set(ranks)
    return s | {1} if 14 in s else s


def grade_hand(hand, board, roll=None):
    """SKILL.md 핸드 등급 (포스트플랍) → (등급, 종류, 근거 목록, 특징 목록)
    백도어 1개만: roll(0~99, 없으면 난수) < BACKDOOR_MIX 이면 약함, 아니면 공기
    해석 1: 보드 페어 = 보드에 정확히 2장인 랭크 (보드 트리플은 무시 규칙 대상 아님)
    해석 2: 오픈엔드 = 한 장으로 완성되는 랭크 2개 (더블 거트샷 포함), 거트샷 = 1개
    해석 3: 넛 플러시 드로우 = 보드에 없는 그 무늬 최고 카드를 내가 가짐
    해석 4: 백도어는 플랍에서만, 리버는 드로우·오버카드·백도어 없음
    """
    hr = [r for r, _ in hand]
    br = [r for r, _ in board]
    all_cnt, board_cnt = Counter(hr + br), Counter(br)
    pocket = hr[0] == hr[1]
    top, bottom = max(br), min(br)
    bp = max([r for r, c in board_cnt.items() if c == 2], default=0)
    key, board_key = rank_key(hand + board), rank_key(board)
    river, flop = len(board) == 5, len(board) == 3
    matches, notes = [], []
    air_reason = '해당 없음' if river else '해당 없음 (백도어도 없음)'

    def add(grade, kind, why):
        matches.append((GRADES.index(grade), kind, why))

    # 1. 스트레이트 이상 (내 카드가 들어가야 인정)
    if key[0] == 6:
        made_big = key[1] in hr or (key[2] in hr and key[2] > bp)
    elif key[0] == 7:
        made_big = board_cnt[key[1]] < 4
    else:
        made_big = key[0] >= 4 and key > board_key
    if made_big:
        add('강함', '메이드 핸드', describe(key))
    elif river and key == board_key:
        notes.append(f'보드 플레이 ({describe(board_key)})')

    # 2. 셋·트리플·페어 (페어드 보드 규칙: 보드 페어보다 낮은 내 페어는 무시)
    sets = [r for r in set(hr) if all_cnt[r] >= 3]
    pairs = sorted([r for r in set(hr) if all_cnt[r] == 2 and r > bp], reverse=True)
    for r in set(hr):
        if all_cnt[r] == 2 and r < bp:
            notes.append(f'무시한 페어: {rank_char(r)} (보드 {rank_char(bp)} 페어보다 낮음)')
    if sets:
        r = max(sets)
        add('강함', '메이드 핸드', ('포카드' if all_cnt[r] == 4 else '셋' if pocket else '트리플') + f' {rank_char(r)}')
    if len(pairs) >= 2:
        add('강함', '메이드 핸드', f'투페어 {rank_char(pairs[0])}, {rank_char(pairs[1])} (내 카드 2장)')
    elif pairs:
        r = pairs[0]
        if pocket:
            if r > top:
                add('강함', '메이드 핸드', f'오버페어 {rank_char(r) * 2}')
            else:
                add('중간', '페어', f'언더페어 포켓 {rank_char(r) * 2}')
        else:
            kick = hr[1] if hr[0] == r else hr[0]
            if r == top and kick >= 10:
                add('강함', '메이드 핸드', f'탑페어 + 좋은 키커 ({rank_char(kick)})')
            elif r == top:
                add('중간', '페어', f'탑페어 약한 키커 ({rank_char(kick)})')
            elif r == bottom and kick >= 13:
                add('중간', '페어', f'바텀페어 + {rank_char(kick)} 키커')
            elif r == bottom:
                add('약함', '페어', f'바텀페어 약한 키커 ({rank_char(kick)})')
            else:
                add('중간', '페어', f'미들·세컨드 페어 ({rank_char(r)})')

    # 3. 드로우·오버카드·백도어 (리버 제외, 스트레이트 이상 완성 시 생략)
    if not river and not made_big:
        fd = nut = bdfd = False
        for s in SUITS:
            mine = sum(1 for _, su in hand if su == s)
            total = mine + sum(1 for _, su in board if su == s)
            if mine and total == 4:
                fd = True
                nut = (max(r for r in range(2, 15) if (r, s) not in board), s) in hand
            elif mine and total == 3:
                bdfd = True
        outs = [x for x in range(2, 15) if straight_high(hr + br + [x]) > straight_high(br + [x])]
        oesd, gut = len(outs) >= 2, len(outs) == 1
        made_pair = bool(sets or pairs)
        over = 0 if pocket or made_pair else sum(1 for r in hr if r > top)
        if fd:
            notes.append('넛 플러시 드로우' if nut else '플러시 드로우')
        if outs:
            notes.append(f'{"오픈엔드" if oesd else "거트샷"} ({"·".join(rank_char(x) for x in outs)})')
        if over:
            notes.append(f'오버카드 {over}장')
        if fd and made_pair:
            add('강함', '드로우', '페어 + 플러시 드로우')
        if oesd and made_pair:
            add('강함', '드로우', '페어 + 오픈엔드')
        if fd and oesd:
            add('강함', '드로우', '콤보 드로우 (플러시 드로우 + 오픈엔드)')
        if fd and over == 2:
            add('강함', '드로우', '콤보 드로우 (플러시 드로우 + 오버카드 2장)')
        if nut:
            add('강함', '드로우', '넛 플러시 드로우')
        if fd:
            add('중간', '드로우', '플러시 드로우 단독')
        if oesd:
            add('중간', '드로우', '오픈엔드 단독')
        if gut and made_pair:
            add('중간', '페어', '페어 + 거트샷')
        if gut:
            add('약함', None, '거트샷 + 오버카드' if over else '거트샷 단독')
        if over == 2:
            add('약함', None, '오버카드 2장')
        if flop:
            bd = ['플러시'] if bdfd and not fd else []
            hole_new, allr = with_low_ace(hr) - with_low_ace(br), with_low_ace(hr + br)
            if not outs and any(len(w & allr) == 3 and w & hole_new for w in WINDOWS):
                bd.append('스트레이트')
            if bd:
                notes.append(f'백도어 {len(bd)}개 ({"·".join(bd)})')
            if len(bd) == 2:
                add('약함', None, '백도어 2개')
            elif bd:  # 백도어 1개: 혼합 (예측 불가)
                roll = random.randrange(100) if roll is None else roll
                mix = f'백도어 1개 (혼합 R={roll}, {BACKDOOR_MIX} 미만이면 약함)'
                if roll < BACKDOOR_MIX:
                    add('약함', None, mix)
                else:
                    air_reason = mix

    if not matches:
        return '공기', None, [air_reason], notes
    g = max(m[0] for m in matches)
    kinds = {m[1] for m in matches if m[0] == g}
    kind = next((k for k in ('메이드 핸드', '페어', '드로우') if k in kinds), None)
    return GRADES[g], kind, [m[2] for m in matches if m[0] == g], notes


# ---------- 승률 ----------
def equity(hero, villain, board):
    """남은 보드 전수(플랍 이후) 또는 몬테카를로(프리플랍) → (승, 찹, 패, 계산 방식)"""
    used = set(hero + villain + board)
    deck = [c for c in DECK if c not in used]
    need = 5 - len(board)
    if need == 5:
        runouts = (random.sample(deck, 5) for _ in range(MC_SAMPLES))
    else:
        runouts = combinations(deck, need)
    win = tie = lose = 0
    for extra in runouts:
        full = board + list(extra)
        h, v = rank_key(hero + full), rank_key(villain + full)
        if h > v:
            win += 1
        elif h < v:
            lose += 1
        else:
            tie += 1
    total = win + tie + lose
    if need == 5:
        method = f'몬테카를로 {total:,}회 (근사)'
    else:
        method = f'전수 {total:,}가지'
    return win / total, tie / total, lose / total, method


# ---------- 출력 ----------
def width(s):
    return sum(2 if unicodedata.east_asian_width(ch) in 'WF' else 1 for ch in s)


def print_table(rows):
    widths = [max(width(row[i]) for row in rows) for i in range(len(rows[0]))]
    for row in rows:
        cells = [cell + ' ' * (w - width(cell)) for cell, w in zip(row[:-1], widths)]
        print('  '.join(cells + [row[-1]]))


def pct(x):
    return f'{x * 100:.1f}%'


# ---------- 명령 ----------
def read_2ptxt(path):
    """2ptxt 응답 파일의 hand:, board: 줄 (각 첫 줄, log: 이전만)"""
    fields = {}
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if line == 'log:':
                break
            k, sep, v = line.partition(': ')
            if sep and k in ('hand', 'board') and k not in fields:
                fields[k] = v.split('(', 1)[0]  # 'As Td (A♠ 10♦)' → 괄호 앞 카드 코드만
    if 'hand' not in fields:
        raise ValueError(f'{path}에 hand: 줄이 없음 (2ptxt 응답 파일인지 확인)')
    return parse_cards(fields['hand']), parse_cards(fields.get('board', ''))


def cmd_helper(args):
    if args[:1] == ['-f']:
        if len(args) != 2:
            raise ValueError('-f 뒤에 2ptxt 응답 파일 경로 하나가 필요')
        hand, board = read_2ptxt(args[1])
        if len(hand) != 2:
            raise ValueError(f'hand는 2장이어야 함 (읽은 값 {cards_str(hand)!r})')
    else:
        cards = parse_cards(' '.join(args))
        if len(cards) < 2:
            raise ValueError('내 핸드 2장이 필요')
        hand, board = cards[:2], cards[2:]
    validate(board, hand + board)

    print(f'hand : {cards_str(hand)} ({hand_notation(hand)})')
    if not board:
        print('stage: 프리플랍')
        return
    print(f'board: {cards_str(board)} ({STREET[len(board)]})')
    best = best_five(hand + board)
    shown = ' '.join(f'[{card_str(c)}]' if c in hand else card_str(c) for c in best)
    print(f'족보 : {describe(rank_key(hand + board))}  {shown}')
    print(f'보드만: {describe(rank_key(board))}')
    cls, why = classify_board(board)
    print(f'보드 분류: {cls} ({why})')
    grade, kind, reasons, notes = grade_hand(hand, board)
    print(f'등급 : {grade}' + (f' ({kind})' if kind and grade in ('강함', '중간') else ''))
    print(f'근거 : {", ".join(reasons)}')
    if notes:
        print(f'특징 : {" / ".join(notes)}')


def analyze(a, b, board, names):
    """양쪽 핸드 + 보드 → 스트리트별 승률 표, 마지막 보드 기준 족보"""
    w = max(width(s) for s in names + ('보드',))

    def label(s):
        return s + ' ' * (w - width(s))

    print(f'{label(names[0])} : {cards_str(a)} ({hand_notation(a)})')
    print(f'{label(names[1])} : {cards_str(b)} ({hand_notation(b)})')
    if board:
        print(f'{label("보드")} : {cards_str(board)}')
    print()
    rows = [['스트리트', '보드', names[0], names[1], '찹', '계산']]
    for n in (0, 3, 4, 5):
        if n > len(board):
            break
        win, tie, lose, method = equity(a, b, board[:n])
        if n == 5:
            method = '결과: ' + (f'{names[0]} 승' if win else f'{names[1]} 승' if lose else '찹')
        rows.append([STREET[n], cards_str(board[:n]) or '-', pct(win), pct(lose), pct(tie), method])
    print_table(rows)
    if board:
        print()
        print(f'족보 ({STREET[len(board)]})')
        for name, hand in zip(names, (a, b)):
            print(f'  {label(name)} : {describe(rank_key(hand + board))}')


def cmd_analysis(args):
    cards = parse_cards(' '.join(args))
    if len(cards) < 4:
        raise ValueError('핸드 A 2장 + 핸드 B 2장이 필요')
    validate(cards[4:], cards)
    analyze(cards[:2], cards[2:4], cards[4:], ('A', 'B'))


def cmd_control(args):
    """control JSON에서 끝난 판의 양쪽 핸드·공개 보드만 사용 (패산·안 깔린 카드는 출력 안 함)"""
    if len(args) != 2:
        raise ValueError('control JSON 파일과 changed seq가 필요')
    path, seq = args
    with open(path, encoding='utf-8') as f:
        try:
            d = json.load(f)
        except json.JSONDecodeError:
            raise ValueError('control 응답이 JSON이 아님') from None
    # changed 확인 시점과 같은 상태인지 확인 (그 사이 새 판이 시작됐으면 중단)
    if str(d.get('seq')) != seq:
        raise ValueError(f'상태가 바뀜 (changed seq {seq}, control seq {d.get("seq")}) → 다시 실행')
    res = d.get('result')
    if not isinstance(res, dict):
        raise ValueError('control에 끝난 판의 결과가 없음')
    hands = d.get('hands') or {}
    p1, p2 = (parse_cards(' '.join(hands.get(p) or [])) for p in ('1p', '2p'))
    if len(p1) != 2 or len(p2) != 2:
        raise ValueError('control에서 양쪽 핸드를 읽지 못함')
    board = parse_cards(' '.join(d.get('board') or []))
    # 실제로 깔린 카드만 허용 (안 깔린 턴·리버 노출 방지)
    full = d.get('board_full')
    if isinstance(full, list):
        shown = set(parse_cards(' '.join(x.get('card', '') for x in full if x.get('revealed') is True)))
        if not set(board) <= shown:
            raise ValueError('보드에 아직 안 깔린 카드가 섞여 있음 → 출력하지 않음')
    validate(board, p1 + p2 + board)

    winner = res.get('winner')
    delta = (res.get('delta') or {}).get(winner)
    outcome = (f'{winner} 승' + (f' ({delta:+d})' if isinstance(delta, int) else '')
               if winner in ('1p', '2p') else str(winner or '-'))
    print(f'판 #{d.get("hand_no")} ({d.get("mode")}) | SB {d.get("sb")} · BB {d.get("bb")}'
          f' | {res.get("type")} → {outcome}')
    print()
    analyze(p1, p2, board, ('1p', '2p'))


COMMANDS = {'helper': (cmd_helper, HELPER_USAGE), 'analysis': (cmd_analysis, ANALYSIS_USAGE),
            'control': (cmd_control, CONTROL_USAGE)}


def main(argv):
    if len(argv) < 2 or argv[1] not in COMMANDS:
        print(f'사용법: {argv[0]} helper|analysis|control [인자...]', file=sys.stderr)
        return 2
    func, usage = COMMANDS[argv[1]]
    args = argv[2:]
    if not args or args[0] in ('-h', '--help'):
        print(usage, file=sys.stdout if args else sys.stderr)
        return 0 if args else 2
    try:
        func(args)
    except (ValueError, OSError) as e:
        print(f'오류: {e}', file=sys.stderr)
        print(usage, file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
