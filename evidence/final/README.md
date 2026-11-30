# Final presentation — Wed 2 Dec 2026, 09:00 PL / 16:00 PH

`Project-D-joint-final.pptx` is the joint PL/PH **working draft**, state 29 Nov 2026 (13 slides). It is not the final submission: qwerty_l3y owns the required condensation to at most 6 slides, the speaker script and the backup video.

The faculty requirements are preserved in [COIL_Rubric_Projects_A_and_D.pdf](COIL_Rubric_Projects_A_and_D.pdf). Key deadlines and acceptance conditions:

- join by **08:45 PL / 15:45 PH**, camera on, display name `Team D · <name>`;
- **10 minutes** including a **live** demo, followed by 10 minutes of questions; all four members speak;
- readings from both cities on one dashboard, a stopped-sensor alert, refused wrong-topic publish, restored stack and measured restore time;
- start the restore before the team's turn and show the finished result and timing log live;
- team dashboard opened live by faculty through their working viewer access;
- submit the final setup guide/runbook, **slides as PDF**, and the minimum-requirements list with proof links before **09:00 PL / 16:00 PH**;
- sample data only; never show passwords or private keys; keep faculty VPN profiles and viewer accounts working until grades are final;
- every member sends the peer evaluation on 2 December.

| Owner | Part |
| --- | --- |
| qwerty_l3y | final 6-slide deck and PDF, speaker script, backup video |
| Jeslito | production (Contabo), Mati and faculty access; live production demo |
| Mykyta | backup speaker for standalone, restore, Szczecin VPN and security |
| Darek | standalone/restore/security evidence and external Nmap; VPN-only SSH closure; rehearsal on Tue 1 Dec if available |

Evidence closes Mon 30 Nov 12:00 PL / 19:00 PH. Anything not evidenced is presented as open. The reusable isolated drill operator is now included at `tests/restore/isolated-functional-drill.sh`; its addition is not a new restore result.

Darek's standalone VPN-only SSH closure, application health checks and full external TCP scan are complete. Open as of 30 Nov: direct client-ID and 1 MB tests on production, faculty VPN/read-only sessions, fresh-VM restore without intervention, and attribution of the repeated external 1720/tcp SYN response. No host listener or firewall/Docker rule explains 1720; do not claim that only WireGuard is open. Update each item only after inspecting its evidence.
