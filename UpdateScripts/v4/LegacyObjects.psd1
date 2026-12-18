# LegacyObjects.psd1  (Framework 4)
# Mapper for Convert-LegacyObjects.ps1: legacy FW3 objects in mission.sqm and
# what they become in FW4. Add / change rules here; no script changes needed.
#
# Each entity (Object / Logic) is checked against Rules from top to bottom;
# the FIRST matching rule wins. All matching is case-insensitive.
#   Name         : label shown in the log
#   DataType     : 'Object' (default) or 'Logic'
#   Types        : classnames the entity must have (omit = any classname)
#   KeepTypes    : regex - Replace keeps these classnames (e.g. already a GOL flag);
#                  ClearInit / Strip still apply
#   NameMatch    : regex the variable name must match (omit = any)
#   InitMatch    : regex the init must match (omit = any)
#   GearBox      : box kind in the init, e.g. [this, ["gearbox","west"]] call GW_Gear_Fnc_Init
#                  The side in that call fills {SIDE} in To (see Sides).
#   Action       : 'Delete'  - remove the entity (sync / crew links are unlinked)
#                  'Replace' - new classname (To)
#                  'Strip'   - only remove init statements (Strip)
#   To           : new classname for Replace. {SIDE} = WEST / EAST / GUER
#   ClearInit    : $true = remove the whole init (new class does it in config)
#   Strip        : regexes - init statements matching one are removed, the rest is kept
@{
    # Side word in the GW_Gear_Fnc_Init call -> {SIDE} class suffix.
    Sides = @{
        west = 'WEST'; blufor = 'WEST'
        east = 'EAST'; opfor = 'EAST'
        independent = 'GUER'; resistance = 'GUER'; guer = 'GUER'; indep = 'GUER'
    }

    Rules = @(
        @{ Name = 'Scoreboard'; Types = @('Land_Billboard_F'); NameMatch = '^scoreboard_'; Action = 'Delete' }
        @{ Name = 'Platoon roster'; Types = @('Land_Billboard_F'); InitMatch = 'PlatoonRoster\.jpg'; Action = 'Delete' }

        @{
            Name = 'Staging flag'; NameMatch = '^flag_(west|east|independent|indep|guer|resistance)_1$'; KeepTypes = '^GOL_'
            Action = 'Replace'; To = 'GOL_Flag_Hellfish'
            Strip = @('(?s)\baddAction\b.*(?<![\w])flag_\w+?_[12](?![\w])', '^this\s+setFlagTexture\b')
        }
        @{
            Name = 'FARP flag'; NameMatch = '^flag_(west|east|independent|indep|guer|resistance)_2$'; KeepTypes = '^GOL_'
            Action = 'Replace'; To = 'GOL_Flagpole_AAC'
            Strip = @('(?s)\baddAction\b.*(?<![\w])flag_\w+?_[12](?![\w])', '^this\s+setFlagTexture\b')
        }

        @{ Name = 'Gear box'; Types = @('Box_NATO_Equip_F'); GearBox = 'gearbox'; Action = 'Replace'; To = 'GOL_GearBox_{SIDE}'; ClearInit = $true }
        @{ Name = 'Team resupply'; Types = @('Box_Syndicate_Ammo_F'); GearBox = 'tiny_box'; Action = 'Replace'; To = 'GOL_TeamResupplybox_{SIDE}'; ClearInit = $true }
        @{ Name = 'Specialist resupply'; Types = @('Box_Syndicate_Wps_F'); GearBox = 'tiny_box_special'; Action = 'Replace'; To = 'GOL_SpecialistResupplybox_{SIDE}'; ClearInit = $true }
        @{ Name = 'Squad resupply'; Types = @('B_supplyCrate_F'); GearBox = 'small_box'; Action = 'Replace'; To = 'GOL_SquadResupplybox_{SIDE}'; ClearInit = $true }
        @{ Name = 'Medical box'; Types = @('ACE_medicalSupplyCrate'); GearBox = 'med_box'; Action = 'Delete' }

        @{ Name = 'Mobile service station'; Types = @('CargoNet_01_box_F'); InitMatch = 'MobileSS'; Action = 'Replace'; To = 'GOL_MobileServiceStation'; ClearInit = $true }
        @{ Name = 'Service helipad'; Types = @('Land_HelipadCivil_F'); Action = 'Replace'; To = 'GOL_Helipad'; ClearInit = $true }

        @{ Name = 'Headlamp module'; DataType = 'Logic'; Types = @('SAN_HeadlampSettings'); Action = 'Delete' }
        @{ Name = 'Arsenal logic'; DataType = 'Logic'; NameMatch = '^GOL_Arsenal_(GL|LMG)$'; Action = 'Delete' }

        @{
            Name = 'Player vehicle'; NameMatch = '^(vehicle|helicopter|jet|mhq)_\d+$'; Action = 'Strip'
            Strip = @('(?<![\w])OKS_(fnc_)?(Mechanized|Helicopter|Jet)(?![\w])')
        }
    )

    # Box kinds that make an object a gear crate. One of these on an object no
    # rule converted is reported as WARN (check by hand).
    GearBoxKinds = @('gearbox', 'tiny_box', 'tiny_box_special', 'small_box', 'med_box')

    # Trigger conditions (whitespace / case ignored, call{} wrapper ignored) that
    # are replaced with Condition (one line per entry, like 3DEN writes it).
    Triggers = @{
        Legacy = @(
            '!({(isNull (objectParent _x))} count thislist isEqualTo 0) && isServer'
            'isServer && !({(isNull (objectParent _x))} count thislist isEqualTo 0)'
        )
        Condition = @(
            'isServer'
            '&& ([thisList] call GW_Common_Fnc_hasGroundPlayer'
            '|| [thisList] call GW_Common_Fnc_hasAircraftPlayer)'
        )
    }

    # Headless clients must be named HC, HC2, HC3, ...
    HeadlessClient = @{ Type = 'HeadlessClient_F'; Names = @('HC', 'HC2', 'HC3', 'HC4', 'HC5') }
}
