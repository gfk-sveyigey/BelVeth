"""Reconcile provisional endpoint occupancy; never rewrite the recorded action."""
from math import dist


def read_anchor(pieces, anchor):
    """A missing health bar is not evidence for an empty cell."""
    near=[p for p in pieces if p['area']==anchor['area'] and dist((p['x'],p['y']),anchor['xy'])<=23]
    return 'occupied' if len(near)==1 else 'unknown'


def reconcile(pred, observations, end_ms, segment):
    """Observations are (PTS, uninterrupted own-planning-view id, anonymous pieces)."""
    action=pred['action']
    if action=='unresolved_displacement': expected=('unknown','unknown')
    elif '_move_to_' in action: expected=('empty','occupied')
    else: expected=('occupied','occupied')
    anchors=[pred['source'],pred['target']]; values=['unknown','unknown']; streak=[None,None]; proofs=[None,None];last=None
    for t,view,pieces in observations:
        if t<end_ms:continue
        if view!=segment or t>end_ms+600:break
        if last is not None and t<=last:continue
        if last is not None and t-last>300:break
        last=t
        for i,a in enumerate(anchors):
            seen=read_anchor(pieces,a)
            if seen=='unknown':
                streak[i]=None;continue
            if streak[i] is None:streak[i]=t
            elif t-streak[i]>=50:
                values[i]=seen; proofs[i]=[streak[i],t]
        if all(proofs):break
    endpoints=[dict(anchor=a,predicted=e,observed=v,evidence_ms=p) for a,e,v,p in zip(anchors,expected,values,proofs)]
    return dict(endpoints=endpoints,contradiction=any(e!='unknown' and v!='unknown' and e!=v for e,v in zip(expected,values)),hero_identity='unknown')
