# Project D — standalone demo and speaker notes

Evidence through 30 November 2026. This segment covers Darek's standalone deployment, B2 restore drill, Szczecin VPN interruption and SSH hardening. Mykyta can deliver it at the 1 December rehearsal if Darek is unavailable.

## Rehearsal and final presentation

Allow about one minute for this segment within the group's 10-minute slot. Keep details in the speaker notes and use the group's existing six-slide plan. Present the live Contabo demonstration with its assigned owner.

> We verified the MQTT-to-dashboard path on the standalone server. All six sensor streams were healthy following the redeployment.
>
> On 25 November we restored a B2 snapshot in an isolated stack. We verified historical readings from both cities, three Grafana dashboards, two alert rules and a new reading through MQTT, Telegraf and InfluxDB. Recovery took 264 seconds from the start of restic to the final check. The active functional phase took 27 seconds. We intervened in the isolated copy during that run, and a clean run on a fresh VM is still open.
>
> We interrupted the Szczecin laptop's WireGuard tunnel for about three minutes. All three Szczecin alerts fired and then returned to Normal. Mati stayed Normal. Each Szczecin sensor queued six readings, and InfluxDB contained 30 sequential readings per sensor with no detected gaps or duplicates.
>
> On 30 November we verified two SSH logins through WireGuard, with public SSH filtered and Grafana and the dashboard still healthy. An external scan also reported an unexplained response on TCP port 1720. Attribution remains open.

## Evidence to show

| Point | Display | Detail for questions |
| --- | --- | --- |
| Standalone deployment | [Post-redeployment health check](post-redeploy-health-b0414de.txt) | The recorded redeployment took 47 seconds and recovered all six streams. |
| B2 restore | [Final timing and checks](functional-restore-2026-11-25/functional-result.txt) and [new reading](functional-restore-2026-11-25/new-reading-result.txt) | The separate file-only run took 9 seconds. Backup freshness at the source cutoff remains unverified. The [restore record](../../tests/restore/restore-log.md) documents the intervention and the corrected Mosquitto checker. |
| Szczecin VPN interruption | [Alert and queue results](vpn-break-szczecin-2026-11-25/log-alert-verification.json) and [InfluxDB sequence check](vpn-break-szczecin-2026-11-25/sequence-analysis.json) | The tunnel was down for 180.299 seconds. The queued readings drained after reconnect and the simulator finished with zero unacknowledged readings. |
| Standalone firewall | [VPN-only SSH verification](vpn-only-ssh-2026-11-30.txt) and [external TCP scan](nmap-tcp-all-vpn-ssh-2026-11-30.txt) | Port 22 was filtered externally. Host checks found no listener, firewall rule or Docker port publication explaining the 1720 response. The full reboot sequence has yet to be verified. |

Use the [requirements and evidence matrix](requirements-evidence.md) for proof links and the [setup runbook](setup-runbook.md) for reproduction. Confirm the open production items with Jeslito before presenting any of them as complete.

## Standalone recording and backup material

1. Show the data path from the simulator through authenticated MQTT over TLS, Telegraf and InfluxDB to Grafana and the Team Dashboard. Match one sensor identifier and timestamp in the database and dashboard.
2. Show the [local processing-delay chart](delay-normal-chart-en.png) if time permits. The 444-sample local baseline has p95 values of 1.944 ms for Szczecin and 2.345 ms for Mati. Both simulators were on the standalone host. The values measure time from payload timestamp to Telegraf processing.
3. Use the [Grafana](browser/grafana-alert2-8x.webm) and [Team Dashboard](browser/team-dashboard-alert2-8x.webm) clips for the stopped-simulator example. Label them as a sensor-silence test. Use the dedicated alert and sequence records for the physical VPN interruption.
4. Show the final restore timing and the new reading, then the VPN-only SSH result. Use sample data and hide credentials, access profiles and tokens.

See the [final presentation requirements and owners](../final/README.md) for the group demo, PDF, speaker script and backup recording.
