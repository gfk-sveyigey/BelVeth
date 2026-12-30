"""Same seeded lobby with trained positioning versus all seats holding position."""
import json
from pathlib import Path
from .m5_arena import game
from .m5_position import PositionTable


def play(out):
    seed=20261230
    ck=json.loads(Path('reports/m5/lobby-v1/checkpoint.json').read_text())
    weights=[ck['candidate'],*ck['opponents'][:7]]
    results={}; lines=['# 八人模拟赛：接入站位', '', '两局使用相同种子 20261230、相同初始棋盘及经济策略，只切换全桌是否允许调整站位。没有可信的对手威胁列，故不提供此观察。', '', '|全桌策略|轮数|实际换位次数|最终名次（席位）|','|---|---:|---:|---|']
    for enabled,name in [(False,'保持开局站位'),(True,'冻结站位策略')]:
        table=PositionTable(seed,8,enabled); rounds=[]
        opening=[dict(carry=b.cells.index('carry'),tank=b.cells.index('tank')) for b in table.boards]
        rank=game(seed,weights,10,rounds.append,position=table)
        changes=sum(s['position']['receipt']!='stay' for r in rounds for s in r['seats'].values())
        results[name]=dict(opening=opening,rounds=rounds,ranking=rank)
        lines.append(f'|{name}|{len(rounds)}|{changes}|'+ ' → '.join(map(str,rank))+'|')
    lines.extend(['','格号从 0 开始，每行 7 格。主输出处于后两排加 3 点模拟战力，坦克处于前两排加 2 点。此规则是人为设定，不是真实战斗校准；这组对照验证动作是否进入结算，不估计站位胜率。'])
    out.mkdir(parents=True,exist_ok=True)
    (out/'report.md').write_text('\n'.join(lines)+'\n'); (out/'replay.json').write_text(json.dumps(results,ensure_ascii=False,separators=(',',':'))+'\n')

if __name__=='__main__':
    import sys
    play(Path(sys.argv[1]))
