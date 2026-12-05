import sys; import os; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
from kp import syllables, M
N="""kanakāṅgī ratnāṅgī gānamūrti vanaspati mānavatī tānarūpī senāvatī hanumattoḍī dhenukā nāṭakapriyā kokilapriyā rūpavatī gāyakapriyā vakuḷābharaṇam māyāmāḷavagauḷa cakravākam sūryakāntam hāṭakāmbarī jhaṅkāradhvani naṭabhairavī kīravāṇī kharaharapriyā gaurīmanoharī varuṇapriyā mārarañjanī cārukeśī sarasāṅgī harikāmbhojī dhīraśaṅkarābharaṇam nāganandinī yāgapriyā rāgavardhinī gāṅgeyabhūṣaṇī vāgadhīśvarī śūlinī calanāṭa sālagam jalārṇavam jhālavarāḷī navanītam pāvanī raghupriyā gavāmbhodhi bhavapriyā śubhapantuvarāḷī ṣaḍvidhamārgiṇī suvarṇāṅgī divyamaṇi dhavaḷāmbarī nāmanārāyaṇī kāmavardhinī rāmapriyā gamanaśramā viśvambharī śyāmaḷāṅgī ṣaṇmukhapriyā siṃhendramadhyamam hemavatī dharmavatī nītimatī kāntāmaṇi ṛṣabhapriyā latāṅgī vācaspati mecakalyāṇī citrāmbarī sucaritrā jyotisvarūpiṇī dhātuvardhanī nāsikābhūṣaṇī kosalam rasikapriyā""".split()
assert len(N)==72
rows=[]
for i,n in enumerate(N,1):
    sy=syllables(n)[:2]
    last=[M[c[-1]] if c else 0 for c,v in sy]
    first=[M[c[0]] if c else 0 for c,v in sy]
    vl=int(''.join(map(str,last[::-1]))); vf=int(''.join(map(str,first[::-1])))
    conj=any(len(c)>1 for c,v in sy)
    rule = 'standard' if vl==i else ('first consonant of conjunct' if vf==i else 'neither')
    rows.append((i,n,vl,vf,conj,rule))
    if rule!='standard': print(i,n,'last→',vl,'first→',vf,rule)
from collections import Counter; print(Counter(r[5] for r in rows), 'with conjunct:',sum(r[4] for r in rows))
import json; json.dump(rows,open('mela.json','w'),ensure_ascii=False)
