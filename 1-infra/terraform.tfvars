# Script 1: teams and machines.
# Every team gets 7 machines: Windows Server 1, Windows Server 2, Windows 10, Ubuntu 1-4
# Each team has its own subnet: team N = 10.(offset+N).1.0/24
# Every city MUST use a different offset (they all peer with the same hub VNet, ranges can't overlap):
#   Quetta  = 0   -> team01 = 10.1.1.x  ... team15 = 10.15.1.x
#   Karachi = 20  -> team01 = 10.21.1.x ... team15 = 10.35.1.x
#   next    = 40  -> 10.41.1.x ...
#   Karachi with 91 teams uses 10.21 ... 10.111 -> the next city must use offset >= 120
team_cidr_offset = 20
# Private IPs per team: .10 Windows Server 1, .12 Windows Server 2, .11 Windows 10,
#                       .20 Ubuntu 1, .21 Ubuntu 2, .22 Ubuntu 3, .23 Ubuntu 4
# By default: RDP open on all Windows VMs, SSH open on all Ubuntu VMs.

prefix   = "ctf"
location = "eastus"   # East US

# ---- VM size per machine (same for every team) -------------------------------
# Any Azure size available in East US works, e.g.:
#   Standard_B2s       2 vCPU /  4 GiB   (cheap)
#   Standard_D4as_v6   4 vCPU / 16 GiB
#   Standard_D8as_v6   8 vCPU / 32 GiB
# Check what's available:  az vm list-skus -l eastus --resource-type virtualMachines -o table
# NOTE: v6 sizes are NVMe-only. Windows Server 2022 and Ubuntu 24.04 images support it;
# if Windows 10 fails with a "disk controller" error, use a v5 size for win10 (e.g. Standard_D8as_v5).
# v6/v7 sizes automatically get the NVMe disk controller (handled in the module).
#
# vCPU QUOTA needed = team_count x (vCPUs of the 4 sizes added up)
#   15 teams x (8+8+8+8) = 480 vCPUs  <- D8as_v6 on everything
#   15 teams x (2+2+2+2) = 120 vCPUs  <- D2as_v6 on everything
#   15 teams x (8+4+2+2) = 240 vCPUs  <- big Windows Server, smaller others
# Check quota:  az vm list-usage --location eastus -o table   (look at "Standard DASv6 Family vCPUs")
#
# Karachi: 7 machines per team -> per team 12 Dsv6 vCPUs (3 Windows x 4) + 8 Dav6 vCPUs (4 Ubuntu x 2)
#   91 teams -> Dsv6 1,092 vCPUs + Dav6 728 vCPUs  (raise quota before applying!)
default_vm_sizes = {
  winsrv  = "Standard_D4s_v6"    # Windows Server 1: 4 vCPU, 16 GiB  (Dsv6)
  winsrv2 = "Standard_D4s_v6"    # Windows Server 2: 4 vCPU, 16 GiB  (Dsv6)
  win10   = "Standard_D4s_v6"    # Windows 10:       4 vCPU, 16 GiB  (Dsv6)
  ubuntu1 = "Standard_D2as_v6"   # Ubuntu 1:         2 vCPU,  8 GiB  (Dav6)
  ubuntu2 = "Standard_D2as_v6"   # Ubuntu 2
  ubuntu3 = "Standard_D2as_v6"   # Ubuntu 3
  ubuntu4 = "Standard_D2as_v6"   # Ubuntu 4
}

# ---- Teams 11+ : small 2-vCPU VMs spread over many regions ----------------------
# East US ran out of quota. Every region has 10 vCPUs PER VM FAMILY, plus a "Total Regional vCPUs" limit.
# Each size profile below uses its own VM families, so several teams fit in one region
# as long as the regional limit allows it (small = 10 vCPUs, the others = 14).
# team01-10 keep East US + the big sizes above (they are NOT touched).
extra_from_team = 11

# New regions only allow 20 public IPs, so in teams 11+ only Windows Server 1 (x.x.x.10) gets one.
# The other 6 machines have a private IP only: reach them from that Windows Server or from Kali.
extra_public_ip_roles = ["winsrv"]

extra_size_profiles = {
  small = {                    # BS family: 3 x 2 + 4 x 1 = 10 vCPUs
    winsrv  = "Standard_B2s"   # 2 vCPU, 4 GiB
    winsrv2 = "Standard_B2s"
    win10   = "Standard_B2s"
    ubuntu1 = "Standard_B1ms"  # 1 vCPU, 2 GiB
    ubuntu2 = "Standard_B1ms"
    ubuntu3 = "Standard_B1ms"
    ubuntu4 = "Standard_B1ms"
  }
  v4 = {                       # DSv4 (6) + DASv4 (8) = 14 vCPUs
    winsrv  = "Standard_D2s_v4"  # 2 vCPU, 8 GiB
    winsrv2 = "Standard_D2s_v4"
    win10   = "Standard_D2s_v4"
    ubuntu1 = "Standard_D2as_v4" # 2 vCPU, 8 GiB
    ubuntu2 = "Standard_D2as_v4"
    ubuntu3 = "Standard_D2as_v4"
    ubuntu4 = "Standard_D2as_v4"
  }
  v6 = {                       # Dsv6 (6) + Dav6 (8) = 14 vCPUs (same families as team01-10)
    winsrv  = "Standard_D2s_v6"
    winsrv2 = "Standard_D2s_v6"
    win10   = "Standard_D2s_v6"
    ubuntu1 = "Standard_D2as_v6"
    ubuntu2 = "Standard_D2as_v6"
    ubuntu3 = "Standard_D2as_v6"
    ubuntu4 = "Standard_D2as_v6"
  }
  v3 = {                       # DSv3 (6) + DSv2 (8) = 14 vCPUs
    winsrv  = "Standard_D2s_v3"  # 2 vCPU, 8 GiB
    winsrv2 = "Standard_D2s_v3"
    win10   = "Standard_D2s_v3"
    ubuntu1 = "Standard_DS2_v2"  # 2 vCPU, 7 GiB (D2_v3 can't boot Gen2 images)
    ubuntu2 = "Standard_DS2_v2"
    ubuntu3 = "Standard_DS2_v2"
    ubuntu4 = "Standard_DS2_v2"
  }
  d4 = {                       # DDSv4 (6) + DDv4 (8) = 14 vCPUs
    winsrv  = "Standard_D2ds_v4"
    winsrv2 = "Standard_D2ds_v4"
    win10   = "Standard_D2ds_v4"
    ubuntu1 = "Standard_D2d_v4"
    ubuntu2 = "Standard_D2d_v4"
    ubuntu3 = "Standard_D2d_v4"
    ubuntu4 = "Standard_D2d_v4"
  }
  e3 = {                       # ESv3 (6) + Eav6 (8) = 14 vCPUs
    winsrv  = "Standard_E2s_v3"  # 2 vCPU, 16 GiB
    winsrv2 = "Standard_E2s_v3"
    win10   = "Standard_E2s_v3"
    ubuntu1 = "Standard_E2as_v6" # 2 vCPU, 16 GiB (E2_v3 can't boot Gen2 images)
    ubuntu2 = "Standard_E2as_v6"
    ubuntu3 = "Standard_E2as_v6"
    ubuntu4 = "Standard_E2as_v6"
  }
  e4 = {                       # EDSv4 (6) + EASv4 (8) = 14 vCPUs
    winsrv  = "Standard_E2ds_v4" # 2 vCPU, 16 GiB
    winsrv2 = "Standard_E2ds_v4"
    win10   = "Standard_E2ds_v4"
    ubuntu1 = "Standard_E2as_v4" # 2 vCPU, 16 GiB
    ubuntu2 = "Standard_E2as_v4"
    ubuntu3 = "Standard_E2as_v4"
    ubuntu4 = "Standard_E2as_v4"
  }
  dv4 = {                      # Dv4 (6) + Ev4 (8) = 14 vCPUs
    winsrv  = "Standard_D2_v4"   # 2 vCPU, 8 GiB
    winsrv2 = "Standard_D2_v4"
    win10   = "Standard_D2_v4"
    ubuntu1 = "Standard_E2_v4"   # 2 vCPU, 16 GiB
    ubuntu2 = "Standard_E2_v4"
    ubuntu3 = "Standard_E2_v4"
    ubuntu4 = "Standard_E2_v4"
  }
}

# One line = one team, in order: first line = team11, second = team12, ...
# "region" = small profile, "region/v4" = v4 profile, etc.
# Regional limit 100 -> 7 profiles v4,v6,v3,d4,e3,e4,dv4 (98 vCPUs), 50 -> v4+v6+v3 (42),
# 25 -> v4 (14) or small+v4 (24), 10 -> small only.
# Once a team exists, don't edit/remove its line (that recreates the team). Add new teams at the end.
extra_team_regions = [
  # -- regional limit 100: 7 teams each (Windows 8-16 GiB) --
  "italynorth/v4",             # team11
  "italynorth/v6",             # team12
  "italynorth/v3",             # team13
  "italynorth/d4",             # team14
  "italynorth/e3",             # team15
  "italynorth/e4",             # team16
  "italynorth/dv4",            # team17
  "polandcentral/v4",          # team18
  "polandcentral/v6",          # team19
  "polandcentral/v3",          # team20
  "polandcentral/d4",          # team21
  "polandcentral/e3",          # team22
  "polandcentral/e4",          # team23
  "polandcentral/dv4",         # team24
  "germanywestcentral/v4",     # team25
  "germanywestcentral/v6",     # team26
  "germanywestcentral/v3",     # team27
  "germanywestcentral/d4",     # team28
  "germanywestcentral/e3",     # team29
  "germanywestcentral/e4",     # team30
  "germanywestcentral/dv4",    # team31
  "switzerlandnorth/v4",       # team32
  "switzerlandnorth/v6",       # team33
  "switzerlandnorth/v3",       # team34
  "switzerlandnorth/d4",       # team35
  "switzerlandnorth/e3",       # team36
  "switzerlandnorth/e4",       # team37
  "switzerlandnorth/dv4",      # team38
  "northeurope/v4",            # team39
  "northeurope/v6",            # team40
  "northeurope/v3",            # team41
  "northeurope/d4",            # team42
  "northeurope/e3",            # team43
  "northeurope/e4",            # team44
  "northeurope/dv4",           # team45
  "uksouth/v4",                # team46
  "uksouth/v6",                # team47
  "uksouth/v3",                # team48
  "uksouth/d4",                # team49
  "uksouth/e3",                # team50
  "uksouth/e4",                # team51
  "uksouth/dv4",               # team52
  "ukwest/v4",                 # team53
  "ukwest/v6",                 # team54
  "ukwest/v3",                 # team55
  "ukwest/d4",                 # team56
  "ukwest/e3",                 # team57
  "ukwest/e4",                 # team58
  "ukwest/dv4",                # team59
  "swedencentral/v4",          # team60
  "swedencentral/v6",          # team61
  "swedencentral/v3",          # team62
  "swedencentral/d4",          # team63
  "swedencentral/e3",          # team64
  "swedencentral/e4",          # team65
  "swedencentral/dv4",         # team66
  "norwayeast/v4",             # team67
  "norwayeast/v6",             # team68
  "norwayeast/v3",             # team69
  "norwayeast/d4",             # team70
  "norwayeast/e3",             # team71
  "norwayeast/e4",             # team72
  "norwayeast/dv4",            # team73
  # -- regional limit 50: 3 teams --
  "israelcentral/v4",          # team74
  "israelcentral/v6",          # team75
  "israelcentral/v3",          # team76
  # -- regional limit 25: 1 team each --
  "uaenorth/v4",               # team77
  "centralindia/v4",           # team78
  # -- regional limit 100: 6 teams --
  "southeastasia/v4",          # team79
  "southeastasia/v6",          # team80
  "southeastasia/v3",          # team81
  "southeastasia/d4",          # team82
  "southeastasia/e3",          # team83
  "southeastasia/e4",          # team84
  # -- West Europe is "not accepting new customers", Spain not approved ->
  #    Israel Central and UAE North were raised to 100: 4 + 3 more teams --
  "israelcentral/d4",          # team85
  "israelcentral/e3",          # team86
  "israelcentral/e4",          # team87
  "israelcentral/dv4",         # team88
  "uaenorth/v6",               # team89
  "uaenorth/v3",               # team90
  "uaenorth/d4",               # team91
]

# ---- Usernames per machine ---------------------------------------------------
# (Windows can't use "administrator"/"admin"; Linux can't use "root")
usernames = {
  winsrv  = "devops"
  winsrv2 = "devops"
  win10   = "devops"
  ubuntu1 = "devops"
  ubuntu2 = "devops"
  ubuntu3 = "devops"
  ubuntu4 = "devops"
}

# ---- Passwords per machine ---------------------------------------------------
# 12+ chars with upper, lower, digit, special. Same for every team.
# Remove a line to give that machine a RANDOM password per team instead.
# (Better: keep passwords in a separate file, e.g. secrets.auto.tfvars, and don't share it)
passwords = {
  winsrv  = "Devops12345$"
  winsrv2 = "Devops12345$"
  win10   = "Devops12345$"
  ubuntu1 = "Devops12345$"
  ubuntu2 = "Devops12345$"
  ubuntu3 = "Devops12345$"
  ubuntu4 = "Devops12345$"
}

# Optional: different passwords for a specific team (overrides the above)
# team_passwords = {
#   team01 = { winsrv = "Team01Srv@2026!", win10 = "Team01W10@2026!" }
# }

# ---- Teams ------------------------------------------------------------------
# How many teams to create. Each team gets 7 VMs (2 Windows Server, 1 Windows 10, 4 Ubuntu).
team_count = 91

# Team names. They are sorted A-Z, then given to team01, team02, ... team15.
# If you list fewer names than team_count, the rest are named "Team 11", "Team 12", ...
team_names = [
    "KHI-3XPL01T",
    "LEXIC0NS",
    "m4lware",
    "M4rkhor",
    "M@$00M H@€k€Rs",
    "M@lwar3_Fre3zone",
    "MalWeb03",
    "Monta Warriors",
    "MubiCTF",
    "N0Tr4c3R",
    "NightRaven",
    "Noob Gang",
    "Obfuscators",
    "P-Defenders",
    "p4wxiÏ€",
    "PacketRaiders",
    "Pak Warriors",
    "PakSec",
    "PKRD",
    "Pwnag3",
    "pwntheprompt",
    "QUEST Nawabshah",
    "r3v0lt",
    "Ravenstrike",
    "Sentinal Squad",
    "Sh4d0ws",
    "Shell Squad",
    "SMOOTH OPERATORS",
    "SUPER",
    "System Acess",
    "Team RootSeekers",
    "The debuggers",
    "The Defectors",
    "The Mavericks",
    "The Shield",
    "The Sneakers Crew",
    "UNC-1337",
    "Vulnyra",
    "VXtended4",
    "ZERO TRACE",
    "{} Not Found",
    "$h4dY_r4t",
    "2G3ND0R0NLY",
    "404 Flag Not Found",
    "4Wizards",
    "Admins",
    "AlphaCortexa",
    "ATOM",
    "B!@ck_Cipher$",
    "BANDON",
    "BenTen",
    "Binary Bandits",
    "Binary Blaze",
    "Bit Busters",
    "BlockCipher-X",
    "Blue Balls Security",
    "Bug Busters",
    "C1b3r5t0rm",
    "cat :flag_pk:",
    "CertBaddie",
    "Chaar Log",
    "Chalti Phirti Cybersecurity",
    "Code Breakers",
    "CodeCrew",
    "Cyber guardians",
    "Cyber Ninjas",
    "Cyber Pulse",
    "Cyber Queens",
    "CyberHunters",
    "d4rk_m4773r",
    "DARK ARMY",
    "Dark4rmy",
    "Dark_Diamonds",
    "Darknet",
    "Deamons",
    "Delta",
    "Dodgersx64",
    "Entr0py",
    "ExploitHunters",
    "EXSILIUM",
    "gg go next",
    "Glitch Busters",
    "H@ck3rs.g0nNa.Ha3k",
    "Hack4Bug",
    "Hacktoria",
    "Hash Hounds",
    "Heartbleed",
    "Helldivers",
    "HIBS",
    "Hollow",
    "K-Electric Warriors",
]

# true  = sort names A-Z before assigning (ascending order)
# false = keep the exact order written above
sort_team_names = false

# Optional: change settings for one team only (use the team id, e.g. team03)
# team_overrides = {
#   team03 = { vm_sizes = { winsrv = "Standard_B2ms" } }
#   team10 = { location = "westeurope" }
# }
