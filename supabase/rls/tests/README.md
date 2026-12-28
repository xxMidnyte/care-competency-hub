# Local SQL tests for 0005_assignment_integrity.sql

A throwaway Postgres + a mock of the relevant tables (`auth.uid()`, `staff_members`,
`organization_members`, `staff_competency_assignments`, the production function
definitions). Not a copy of the real schema — extend the mock when you test other scripts.

```bash
# start a scratch cluster (not as root), e.g. on port 5433, then:
P="psql -h <socket-dir> -p 5433 -d postgres -v ON_ERROR_STOP=1 -q"
$P -f setup.sql
psql ... -d t5 -f ../0002_function_hardening.sql
psql ... -d t5 -f ../0005_assignment_integrity.sql
$P -f data.sql && $P -f harness.sql && $P -f scenarios.sql   # prints PASS/FAIL per case
```
Last run: 40 passed, 0 failed (includes forged score, other staff, anon, direct REST-style
UPDATEs, manager override, locked/verified rows, and function privileges).

`unify.sql` tests `0006_unify_assignments.sql`: on a fresh `setup.sql` + 0002 + 0005, run
`psql ... -d t5 -f unify.sql`. Last run: 9 passed, 0 failed.
