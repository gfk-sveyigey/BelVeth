"""Play one preassigned lobby; report all rounds, including after candidate elimination."""
import json
from pathlib import Path
from scripts.m5_arena import game


def play(out):
    ck = json.loads(Path('reports/m5/lobby-v1/checkpoint.json').read_text())
    weights = [ck['candidate'], *ck['opponents'][:7]]
    rounds = []
    seed = 20261230
    ranks = game(seed, weights, 10, rounds.append)
    replay = dict(schema=1, seed=seed, opening_gold=10, candidate=0, weights=weights,
                  rounds=rounds, ranking=ranks)
    out.mkdir(parents=True, exist_ok=True)
    (out/'replay.json').write_text(json.dumps(replay, separators=(',', ':'))+'\n')
    lines = ['# 一场完整的八人模拟赛', '', f'席位 0 是冻结候选。固定种子 {seed}，初始金币 10。共 {len(rounds)} 轮，候选第 {ranks.index(0)+1} 名。',
             '最终排名（冠军在前，数字为席位）：'+' → '.join(map(str,ranks))+'。', '',
             '这是三条抽象阵容的离线比赛，不是云顶客户端对局。血量低于零表示淘汰；镜像战不改变被复制席位的结算。', '',
             '|轮次|开轮人数|候选行动|对手席位|结算金币|结算血量|本轮淘汰席位|','|---:|---:|---|---|---:|---:|---|']
    names=dict(save='攒钱',xp='买经验',pivot='转阵',buy='买牌',roll='刷新')
    for r in rounds:
        seats=r['seats']; c=seats.get(0); dead=', '.join(str(k) for k,v in seats.items() if v['after']['hp']<=0) or '—'
        cells=[r['round'],len(seats),names[c['action']] if c else '已淘汰',str(c['opponent'])+('（镜像）' if c['mirror'] else '') if c else '—',c['after']['gold'] if c else '—',c['after']['hp'] if c else '—',dead]; lines.append('|'+'|'.join(map(str,cells))+'|')
    (out/'report.md').write_text('\n'.join(lines)+'\n')


if __name__=='__main__':
    import sys
    play(Path(sys.argv[1]))
