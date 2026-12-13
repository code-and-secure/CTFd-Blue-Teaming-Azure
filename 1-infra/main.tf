locals {
  # The 4 machines every team gets. host = last octet of the private IP.
  roles = {
    winsrv  = { label = "Windows Server 1", os = "windows", host = 10, suffix = "ws" }
    winsrv2 = { label = "Windows Server 2", os = "windows", host = 12, suffix = "ws2" }
    win10   = { label = "Windows 10", os = "windows", host = 11, suffix = "w10" }
    ubuntu1 = { label = "Ubuntu 1", os = "linux", host = 20, suffix = "u1" }
    ubuntu2 = { label = "Ubuntu 2", os = "linux", host = 21, suffix = "u2" }
    ubuntu3 = { label = "Ubuntu 3", os = "linux", host = 22, suffix = "u3" }
    ubuntu4 = { label = "Ubuntu 4", os = "linux", host = 23, suffix = "u4" }
  }

  # Build team01..teamNN from team_count + team_names
  names = var.sort_team_names ? sort(var.team_names) : var.team_names

  team_list = {
    for i in range(var.team_count) : format("team%02d", i + 1) => {
      display_name = i < length(local.names) ? local.names[i] : format("Team %02d", i + 1)
      # Unique range per team: team N -> 10.(offset+N).0.0/16, subnet 10.(offset+N).1.0/24
      vnet_cidr   = cidrsubnet(var.base_cidr, 8, var.team_cidr_offset + i + 1)
      subnet_cidr = cidrsubnet(cidrsubnet(var.base_cidr, 8, var.team_cidr_offset + i + 1), 8, 1)
      override     = lookup(var.team_overrides, format("team%02d", i + 1), null)
      # Spread over many regions: team extra_from_team gets extra_team_regions[0], the next team [1], ...
      # Entry = "region" (size profile "small") or "region/profile", e.g. "italynorth/v4"
      extra_entry = (i + 1 >= var.extra_from_team && i + 1 - var.extra_from_team < length(var.extra_team_regions)
      ? split("/", var.extra_team_regions[i + 1 - var.extra_from_team]) : null)
    }
  }

  team_extra = {
    for k, tt in local.team_list : k => {
      region  = tt.extra_entry == null ? null : trimspace(tt.extra_entry[0])
      profile = tt.extra_entry == null ? null : (length(tt.extra_entry) > 1 ? trimspace(tt.extra_entry[1]) : "small")
    }
  }

  # Size profiles used in extra_team_regions that don't exist in extra_size_profiles
  unknown_profiles = setsubtract(
    toset([for k, e in local.team_extra : e.profile if e.profile != null]),
    keys(var.extra_size_profiles)
  )

  # Last team number that has a region in extra_team_regions
  extra_last_team = var.extra_from_team - 1 + length(var.extra_team_regions)

  # Deploy in parts: only the first deploy_up_to teams are created (names/IPs stay the same,
  # so team05 is always the same team no matter which batch creates it).
  deploy_up_to = min(coalesce(var.deploy_up_to, var.team_count), var.team_count)

  teams = {
    for k, tt in local.team_list : k => {
      display_name = tt.display_name
      # team_overrides > extra_team_regions > default region
      location     = coalesce(try(tt.override.location, null), local.team_extra[k].region, var.location)
      vnet_cidr    = coalesce(try(tt.override.vnet_cidr, null), tt.vnet_cidr)
      subnet_cidr  = coalesce(try(tt.override.subnet_cidr, null), tt.subnet_cidr)
      vms = {
        for r, rd in local.roles : r => {
          label         = rd.label
          os            = rd.os
          # team_overrides > size profile (teams in extra_team_regions) > default_vm_sizes
          size = coalesce(
            try(tt.override.vm_sizes[r], null),
            try(var.extra_size_profiles[local.team_extra[k].profile][r], null),
            var.default_vm_sizes[r]
          )
          image         = try(tt.override.vm_images[r], var.default_vm_images[r])
          private_ip    = cidrhost(coalesce(try(tt.override.subnet_cidr, null), tt.subnet_cidr), rd.host)
          computer_name = "${k}-${rd.suffix}"
          username      = var.usernames[r]
        }
      }
    } if tonumber(substr(k, 4, -1)) <= local.deploy_up_to
  }
}

module "team" {
  source   = "../modules/team"
  for_each = local.teams

  prefix       = var.prefix
  team_key     = each.key
  display_name = each.value.display_name
  location     = each.value.location
  vnet_cidr    = each.value.vnet_cidr
  subnet_cidr  = each.value.subnet_cidr
  vms          = each.value.vms
  tags         = var.tags

  # team01-10: every machine has a public IP. Teams in extra_team_regions: only extra_public_ip_roles.
  public_ip_roles = local.team_extra[each.key].region != null ? var.extra_public_ip_roles : null

  # team-specific password > global password per machine > random
  passwords = merge(var.passwords, try(var.team_passwords[each.key], {}))
}

# Stop with a clear message if the names don't fit the count
resource "terraform_data" "check_team_names" {
  input = var.team_count

  lifecycle {
    precondition {
      condition     = length(var.team_names) <= var.team_count
      error_message = "You gave ${length(var.team_names)} team names but team_count is ${var.team_count}. Increase team_count or remove names."
    }
    precondition {
      condition     = length(distinct(var.team_names)) == length(var.team_names)
      error_message = "team_names contains duplicates."
    }
    precondition {
      condition     = length(setsubtract(keys(var.team_overrides), keys(local.team_list))) == 0
      error_message = "team_overrides has team ids that don't exist (valid: team01..${format("team%02d", var.team_count)})."
    }
    precondition {
      condition     = length(local.unknown_profiles) == 0
      error_message = "extra_team_regions uses size profiles that are not in extra_size_profiles: ${join(", ", local.unknown_profiles)}."
    }
    precondition {
      condition     = length(var.extra_team_regions) == 0 || local.deploy_up_to <= local.extra_last_team
      error_message = "extra_team_regions only covers teams up to ${format("team%02d", local.extra_last_team)}, but you are deploying up to ${format("team%02d", local.deploy_up_to)}. Add more regions (after raising their quota) or use -var deploy_up_to=${local.extra_last_team}."
    }
  }
}
