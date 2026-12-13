# Blue-team CTF lab on Azure (Terraform)

Builds an isolated lab per team for a blue-team CTF and a shared Kali VM that reaches every
team. Teams can be spread over many Azure regions when one region runs out of quota.

## At a glance

| | |
|---|---|
| **Teams** | **91** (team01 … team91) |
| **VMs per team** | **7**: 2 Windows Server 2022, 1 Windows 10, 4 Ubuntu 24.04 (637 VMs in total) |
| **Public IP per team** | **1**, on **Windows Server 1** only. The other 6 VMs are private. |
| **Internet** | Only Windows Server 1 (after `3-internet`) |
| **Per team** | own resource group, VNet, subnet `/24`, NSG |
| **Team ↔ team** | blocked (teams are never peered with each other) |
| **Kali** | reaches every VM of every team over VNet peering (`7-peering`) |
| **Regions** | 14 (East US + 13 others, chosen by quota) |
| **VM size** | team11-91: 2 vCPU per VM, Windows 8-16 GiB, Ubuntu 7-16 GiB RAM · team01-10: Windows 4 vCPU / 16 GiB, Ubuntu 2 vCPU / 8 GiB |

## What one team looks like

Team N uses subnet `10.(offset+N).1.0/24` (Karachi: offset `20`, so team01 = `10.21.1.x`,
team91 = `10.111.1.x`).

| Machine          | Role key            | Private IP   | Public IP | Internet after 3-internet |
|------------------|---------------------|--------------|-----------|---------------------------|
| Windows Server 1 | `winsrv`            | x.x.x.10     | ✅ yes    | ✅ allowed                 |
| Windows Server 2 | `winsrv2`           | x.x.x.12     | ❌ private | ❌ blocked                 |
| Windows 10       | `win10`             | x.x.x.11     | ❌ private | ❌ blocked (activation ok) |
| Ubuntu 1-4       | `ubuntu1`-`ubuntu4` | x.x.x.20-.23 | ❌ private | ❌ blocked                 |

- Players RDP into **Windows Server 1** (its public IP) and reach the other 6 machines from there.
- The 7 VMs of a team share one subnet and always reach each other (ping, RDP, SSH, SMB, WinRM).
- The shared Kali VM reaches all 7 VMs of every team by private IP.
- One public IP per team keeps every region far below Azure's default limit of 20 public IPs.
  It is set by `extra_public_ip_roles = ["winsrv"]` in `1-infra/terraform.tfvars`.

> Karachi note: team01-10 were created first (East US, before this setting) and have a public IP
> on all 7 machines. Every team from team11 on has the single public IP on Windows Server 1.

## Folder structure

Run the steps in this order (4 only when asked, 6 only after the event):

```
ctf-azure/
├── modules/team/   one team = RG + VNet + subnet + NSG + 7 VMs (+ public IPs) + open RDP/SSH
├── 10-quota/       Step 0: quota report - which regions / VM sizes still have room
├── 1-infra/        Step 1: create the teams and VMs (deploy-in-batches.ps1)
├── 2-config/       Step 2: setup scripts on Windows Server + Windows 10 (ping, WinRM HTTPS)
├── 3-internet/     Step 3: block internet on every VM except Windows Server 1 (internet.ps1)
├── 7-peering/      Step 4: peer every team with the shared hub so Kali reaches all VMs
├── 5-sheet/        Step 5: Excel sheet with every machine, credentials and region
├── 4-access/       On request: Windows Server RDP only from the team's source IP
├── 8-poweroff/     Power OFF team VMs, 10 teams at a time
├── 9-poweron/      Power ON team VMs, 10 teams at a time
└── 6-destroy/      After the event: destroy everything (never the shared dpch-2026-rg)
```

## One-time setup (VS Code on Windows)

1. Install the **Azure CLI** and **Terraform** (or **OpenTofu**: replace `terraform` with `tofu`).
2. VS Code extensions: **HashiCorp Terraform** and **Azure Resources**.
3. Log in from a PowerShell terminal. The tenant requires MFA, so use the claims challenge.
   Replace `<tenant-id>` and `<subscription-id>` with your own (never commit the real values):

```powershell
# start clean (also fixes "token expired" / MFA errors in the middle of a run)
az logout
az account clear

# log in with MFA and pick the subscription
az login --tenant <tenant-id> --scope "https://management.core.windows.net//.default" --claims-challenge "eyJhY2Nlc3NfdG9rZW4iOnsiYWNycyI6eyJlc3NlbnRpYWwiOnRydWUsInZhbHVlcyI6WyJwMSJdfX19"
az account set --subscription <subscription-id>

# Terraform reads the subscription from this variable
$env:ARM_SUBSCRIPTION_ID = "<subscription-id>"

# allow the .ps1 scripts of this repo to run in this terminal only
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```

Do this in every new terminal. Run long commands (deploys, applies, checks) in your own
terminal and keep it open until they finish.

## Step 0: check quota (`10-quota`)

```powershell
cd 10-quota
.\quota-report.ps1                         # all regions -> quota-report.xlsx (needs Excel)
.\quota-report.ps1 -Csv                    # 3 CSV files instead
.\quota-report.ps1 -Region uaenorth,japaneast
.\quota-report.ps1 -Vcpus 2,4,8 -MaxRamGB 32 -TeamVcpus 14 -TeamPublicIps 1
```

Read-only, ~2-4 minutes for all regions. Tabs:

- **Regions**: Total Regional vCPUs and public IPs (limit / used / free) and how many teams fit.
- **Sizes**: every size with 2 or 4 vCPUs and 2-16 GiB RAM this subscription may use there,
  its family, the family's free quota, **Gen2 yes/no** and how many VMs of it fit.
- **Families**: vCPU quota per VM family per region.

It cannot see regions that are "not accepting new customers" or pending quota requests.

### How Azure quota limits a team

Three limits must all fit, **per region**:

1. **Total Regional vCPUs** (often 10 on a new subscription; raise it in the portal: Quotas → Compute).
2. **vCPUs per VM family** (usually 10 per family). Each team in a region should use a
   **different family**, which is why `1-infra` has size profiles (see below).
3. **Public IP addresses** (often 20 per region; Quotas → Networking).

Also: Ubuntu 24.04 / Windows images are **Gen2**, so Gen1-only sizes (`D2_v3`, `E2_v3`, ...)
fail. The B-series v1 family (`Standard BS Family`) is end-of-life and cannot be raised.

## Step 1: create the teams (`1-infra`)

Main settings in `1-infra/terraform.tfvars`:

| Setting | What it does |
|---|---|
| `prefix` | Part of every resource name. Use a different one per city in a shared subscription. |
| `location` | Default region (team01-10 in Karachi: `eastus`). |
| `team_cidr_offset` | Shifts the team ranges. **Every city needs a different one** (Quetta `0`, Karachi `20`, next city `>= 120`). |
| `team_count`, `team_names` | How many teams and their names (assigned to team01, team02, ... in order). |
| `default_vm_sizes`, `usernames`, `passwords` | Per machine role, for the default region. |
| `extra_from_team` | First team that uses the settings below (Karachi: `11`). |
| `extra_team_regions` | One line per team: `"region"` or `"region/profile"`, e.g. `"italynorth/v4"`. |
| `extra_size_profiles` | Named size sets (`small`, `v4`, `v6`, `v3`, `d4`, `e3`, `e4`, `dv4`). Each uses its own VM families, so up to 7 teams fit in a 100-vCPU region. |
| `extra_public_ip_roles` | Which machines get a public IP in those teams (`["winsrv"]`). |
| `team_overrides` | Optional per-team region / size / image. |

Size profiles used for Karachi (all Gen2, 2 vCPUs per VM, 14 vCPUs per team):

| Profile | Windows (x3)        | Linux (x4)          | Families          |
|---------|---------------------|---------------------|-------------------|
| `v4`    | D2s_v4 (8 GiB)      | D2as_v4 (8 GiB)     | DSv4 + DASv4      |
| `v6`    | D2s_v6 (8 GiB)      | D2as_v6 (8 GiB)     | Dsv6 + Dav6       |
| `v3`    | D2s_v3 (8 GiB)      | DS2_v2 (7 GiB)      | DSv3 + DSv2       |
| `d4`    | D2ds_v4 (8 GiB)     | D2d_v4 (8 GiB)      | DDSv4 + DDv4      |
| `e3`    | E2s_v3 (16 GiB)     | E2as_v6 (16 GiB)    | ESv3 + Eav6       |
| `e4`    | E2ds_v4 (16 GiB)    | E2as_v4 (16 GiB)    | EDSv4 + EASv4     |
| `dv4`   | D2_v4 (8 GiB)       | E2_v4 (16 GiB)      | Dv4 + Ev4         |
| `small` | B2s (4 GiB)         | B1ms (2 GiB)        | BS (10 vCPUs/team)|

Deploy in batches of 10 teams (recommended):

```powershell
cd 1-infra
terraform init
.\deploy-in-batches.ps1                           # team01-10, 11-20, ... up to team_count
.\deploy-in-batches.ps1 -From 41                  # resume at team41
.\deploy-in-batches.ps1 -From 11 -To 61           # stop at team61
.\deploy-in-batches.ps1 -Only 30                  # one apply: make sure team01-30 exist
.\deploy-in-batches.ps1 -From 61 -Parallelism 10  # gentler on Azure if connections drop
.\deploy-in-batches.ps1 -Pause                    # ask before each batch
```

A failed batch is retried automatically (`-Retries 3`, 30 s apart); resources already created are kept.

> **Never** run `-Only N` (or `-var deploy_up_to=N`) with N **lower** than the teams that exist:
> Terraform destroys the teams above N. Once a team exists, don't edit or remove its line in
> `extra_team_regions` (that moves = recreates it); add new teams at the end.

## Step 2: setup scripts on the Windows machines (`2-config`)

Runs `scripts/common-windows.ps1` (ping, PS Remoting, WinRM HTTPS 5986) plus
`windows-server.ps1` / `windows10.ps1` on Windows Server 1, Windows Server 2 and Windows 10
of every team through Azure Run Command (no public IP needed). Ubuntu only if you add it to `setup_roles`.

```powershell
cd ..\2-config
terraform init
terraform apply -parallelism=20
terraform output setup_errors                # {} = every VM succeeded
.\check-winrm.ps1 -Team team11,team45,team91 # spot check (read-only)
.\check-winrm.ps1 -Parallel 50               # all Windows VMs (~5 min for 273)
```

VMs must be running. Editing a script and applying again re-runs it on every VM.

## Step 3: block internet except Windows Server 1 (`3-internet`)

```powershell
cd ..\3-internet
terraform init
.\internet.ps1 -Status                  # which teams are blocked now
.\internet.ps1 -From 51 -To 91          # block team51-91
.\internet.ps1 -From 1 -To 50           # block team01-50 too (already blocked teams STAY blocked)
.\internet.ps1 -Team team05,team33      # only these teams
.\internet.ps1                          # all teams
.\internet.ps1 -From 5 -To 5 -Unblock   # give team05 its internet back
```

Per blocked team: subnet ↔ subnet allowed, Windows Server 1 → internet allowed, Windows
activation (TCP 1688) allowed, everything else → internet denied. NSG rules only, so the VMs
don't need to be running. The current team list is kept in `lock-teams.tfvars.json`.

To re-run setup scripts that need downloads: `.\internet.ps1 -Unblock` for those teams,
apply `2-config`, then block them again.

## Step 4: connect the shared Kali VM (`7-peering`)

The shared resource group `dpch-2026-rg` (VNet `vnet-eastus-1`, `172.16.0.0/16`) holds CTFd,
the challenges VM and Kali (private `172.16.2.4`). This step peers every team VNet with the hub
(cross-region peering works) and adds NSG rules per team:

- Kali ↔ all team VMs: **allowed** (any port, both directions)
- CTFd / challenges VM ↔ team VMs over the private network: **blocked**
- Team ↔ other teams: still blocked

```powershell
cd ..\7-peering
terraform init
terraform apply -parallelism=20      # 6 resources per team; peerings can take ~9 min each
```

From Kali: `ping 10.31.1.10`, `ssh devops@10.31.1.20`, `xfreerdp /v:10.31.1.10 /u:devops`.

## Step 5: credentials sheet (`5-sheet`)

```powershell
cd ..\5-sheet
.\make-sheet.ps1          # -> ctf-credentials.xlsx (needs Excel; close the old file first)
.\make-sheet.ps1 -Csv     # -> ctf-credentials.csv
```

One row per machine: Team ID, Team Name, Machine, Access (RDP/SSH), Public IP
(`(none - private only)` where there is none), Username, Password, Private IP, Computer Name,
Region. Only reads `1-infra`'s state; re-run whenever `1-infra` changes.

## On request: lock Windows Server RDP to the team's IP (`4-access`)

Edit `4-access/terraform.tfvars`:

```hcl
team_source_ips = {
  team01 = ["203.0.113.11/32"]
  team02 = ["203.0.113.12/32"]
}
admin_source_ips = ["<your organizer IP>/32"]   # recommended, so you keep access
close_other_vms  = false                        # true = also close public RDP/SSH on the other VMs
```

```powershell
cd ..\4-access
terraform init
terraform apply
terraform output teams_still_open    # teams without an IP yet
```

Only listed teams are locked. `terraform destroy` here reopens RDP from anywhere.

## Power off / on (`8-poweroff`, `9-poweron`)

Both work in groups of 10 teams (01-10, 11-20, ...): one group is switched, the script waits
until all its VMs are off / running, then moves on. VMs already in the target state are skipped.

**8-poweroff** (run from `8-poweroff`, asks you to type `OFF` once):

| Command | What it does |
|---|---|
| `.\poweroff.ps1` | All teams: team01–10, waits until off, then 11–20, 21–30 … 91 |
| `.\poweroff.ps1 -From 71 -To 80` | Only team71–80 |
| `.\poweroff.ps1 -From 41` | team41–50, then 51–60 … up to 91 |
| `.\poweroff.ps1 -Pause` | Asks "Continue with team11–team20? (y/n)" before each next group |
| `.\poweroff.ps1 -Team team05,team33` | Only these teams |
| `.\poweroff.ps1 -TeamsPerBatch 5` | Groups of 5 teams |
| `.\poweroff.ps1 -NoWait` | Sends all groups one after another without waiting |
| `.\poweroff.ps1 -Force` | No "type OFF" confirmation |

**9-poweron** (run from `9-poweron`, no confirmation):

| Command | What it does |
|---|---|
| `.\poweron.ps1` | All teams: team01–10, waits until running, then 11–20, 21–30 … 91 |
| `.\poweron.ps1 -From 71 -To 80` | Only team71–80 |
| `.\poweron.ps1 -From 41` | team41–50, then 51–60 … up to 91 |
| `.\poweron.ps1 -Pause` | Asks "Continue with team11–team20? (y/n)" before each next group |
| `.\poweron.ps1 -Team team05,team33` | Only these teams |
| `.\poweron.ps1 -TeamsPerBatch 5` | Groups of 5 teams |
| `.\poweron.ps1 -NoWait` | Sends all groups one after another without waiting |

`poweroff.ps1` is in `8-poweroff` and `poweron.ps1` in `9-poweron`: `cd` into the right folder first.

Off = deallocated: no VM cost (disks and public IPs still cost a little). IPs, passwords,
NSG rules and peerings stay the same. Windows needs ~2-4 min after "running" before RDP works.

## After the event: destroy everything (`6-destroy`)

```powershell
cd ..\6-destroy
.\destroy-all.ps1
```

Shows what will be deleted, asks you to type `DESTROY`, then destroys `7-peering` →
`4-access` → `3-internet` → `2-config` → `1-infra`. Only this folder's state, so a Karachi copy
destroys only Karachi. `dpch-2026-rg` is **never deleted**; only this city's peering links in it.

## NSG rules per team

| Priority | Dir | Rule                                              | From step  |
|----------|-----|---------------------------------------------------|------------|
| 100      | In  | Allow subnet → subnet (team VMs talk / ping)      | 3-internet |
| 100      | Out | Allow subnet → subnet                             | 3-internet |
| 110      | Out | Allow Windows Server 1 → Internet                 | 3-internet |
| 120      | Out | Allow Windows activation (KMS, TCP 1688)          | 3-internet |
| 150      | In  | Allow Kali (172.16.2.4) → team VMs                | 7-peering  |
| 150      | Out | Allow team VMs → Kali                             | 7-peering  |
| 160      | In  | Deny rest of hub (CTFd, challenges) → team VMs    | 7-peering  |
| 160      | Out | Deny team VMs → rest of hub                       | 7-peering  |
| 300      | In  | Allow team source IP(s) → Windows Server 1 3389   | 4-access   |
| 305      | In  | Allow organizer IP(s) → all VMs 22/3389           | 4-access   |
| 310      | In  | Deny Internet → Windows Server 1 3389             | 4-access   |
| 320      | In  | Deny Internet → other VMs 22/3389 (optional)      | 4-access   |
| 1000     | In  | Allow any → Windows VMs 3389                      | 1-infra    |
| 1010     | In  | Allow any → Ubuntu VMs 22                         | 1-infra    |
| 4000     | Out | Deny * → Internet                                 | 3-internet |

Lower number wins. The NSG in `modules/team` intentionally has **no inline `security_rule {}`
blocks**; keep it that way, or re-applying 1-infra would delete the rules of the other steps.

## Troubleshooting

| Error | Cause | Fix |
|---|---|---|
| `HTTP response was nil; connection may have been reset` | Network dropped mid-request | Run the same command again (lower `-parallelism`). If the next run says "already exists", import it (below). |
| `a resource with the ID ... already exists - ... needs to be imported` | Azure created it but Terraform lost the answer | `terraform import '<address from the error>' '<ID from the error>'` in that folder, then apply again. |
| `PublicIPCountLimitReached` | 20 public IPs per region | Raise "Public IP Addresses" (Quotas → Networking) or use fewer public IPs (`extra_public_ip_roles`). |
| `cannot boot Hypervisor Generation '2'` | Gen1-only size (e.g. `D2_v3`, `E2_v3`) | Pick a size with Gen2 = yes in the quota report. |
| `The selected region is currently not accepting new customers` | Azure capacity restriction (e.g. West Europe) | Move those teams to another region; quota raises don't help. |
| `QuotaExceeded` / family limit | Regional or family vCPU quota | Check `10-quota`, request more, or use another size profile. |
| `Error acquiring the state lock` | Another Terraform run is still active, or one was killed | Wait for it to finish. Never press Ctrl+C twice. |

## New city

Copy the whole `ctf-azure` folder. In the copy delete every `terraform.tfstate*`, every
`.terraform` folder, `3-internet/lock-teams.tfvars.json`, `5-sheet/ctf-credentials.*` and
`10-quota/quota-report*`. Then in `1-infra/terraform.tfvars` change `prefix` (if same
subscription), `team_cidr_offset` (Karachi uses 10.21-10.111, so the next city needs `>= 120`),
`location`, `team_count`, `team_names` and the `extra_*` settings. Run `10-quota` first.

## Security notes

- **Passwords** are in `1-infra/terraform.tfvars`, every `terraform.tfstate` and the credentials
  sheet. Don't commit or share them: move `passwords` to `secrets.auto.tfvars` (git-ignored) or
  replace them with placeholders before pushing.
- Never commit `*.tfstate`, `.terraform/`, `ctf-credentials.*`, `quota-report*` or
  `lock-teams.tfvars.json`.
- **Before 4-access, RDP/SSH are open to the whole internet** and get scanned and brute-forced
  within minutes. Use strong passwords and lock access as early as possible.
- **Windows 10** is past end of support; Azure only offers it with eligible licensing. Check:
  `az vm image list --publisher MicrosoftWindowsDesktop --offer Windows-10 --all -o table`.
