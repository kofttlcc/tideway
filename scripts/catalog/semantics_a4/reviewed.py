"""Single T1-A manual registry; no syntax-based automatic promotion."""
from common import *
from review_parent import rules as parent_rules
from review_timers import rules as timer_rules
from review_auth import rules as auth_rules
from review_backend import rules as backend_rules
def rules():
 rows=parent_rules()+timer_rules()+auth_rules()+backend_rules()
 ids=[r['original_identity']['original_id'] for r in rows]
 assert len(ids)==len(set(ids))==120
 assert set(ids)=={r['original_id'] for r in target_rows()}
 return sorted(rows,key=lambda r:r['original_identity']['original_id'])
