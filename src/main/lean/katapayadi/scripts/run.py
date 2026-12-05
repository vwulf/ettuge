import sys; import os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from kp import decode
from data import D
bad=0
for g,ph,val,ltr,*rest in D:
    d=decode(ph,ltr=bool(ltr))
    ok = d.lstrip('0')==val.lstrip('0')
    if not ok: bad+=1; print('MISMATCH',g,ph,'decoded',d,'printed',val)
print(len(D),'rows',bad,'mismatches')
