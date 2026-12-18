# ObsoleteClassnames.psd1
# Data set used by Remove-ObsoleteMods.ps1.
# Edit this file to add more removed mods / classnames. No code changes needed.
#
#   Addons         CfgPatches names stripped from mission.sqm addons[] and AddonsMetaData.
#   AddonPrefixes  Same as Addons, but matched by CfgPatches name prefix.
#   AddonSuffixes  Same as Addons, but matched by CfgPatches name suffix.
#   AddonRenames   Old CfgPatches name = New CfgPatches name (mod renamed its addon). Renamed in mission.sqm
#                  addons[] and AddonsMetaData (dropped there if the new name is already listed).
#   Replace        Old classname = New classname (vanilla, or a kept mod for wrong names). Applied to mission.sqm objects
#                  (type=, inventory, init strings) and all script files (*.sqf, *.hpp, *.ext ...).
#                  Pylon loadouts are cleared on replaced mission.sqm objects (vanilla defaults are used).
#   RemoveClasses  Exact classnames with no vanilla equivalent. mission.sqm objects are DELETED,
#                  script tuples like ["Class",[pos],...] are deleted, anything else is reported.
#   RemovePrefixes Same as RemoveClasses, but matched by classname prefix.
#   RemoveSuffixes Same as RemoveClasses, but matched by classname suffix.
#   ReportClasses  Weapons/magazines from removed mods. Only reported (manual fix).
@{
    Addons = @(
        # Munitions Armoury - Chemlight Weight Reduction (no classes, config patch only)
        'Chemlight_WeightReduction'

        # Spear static launcher (WNZ)
        'WNZ_Spear_Static_B'

        # LHA (lordPeral)
        'Peral_LHA'

        # Milsim Structures
        'Bro_Structures', 'Bro_1story_A', 'Bro_3story', 'Bro_Structures_Airport', 'Bro_Structures_Common',
        'Bro_Structures_CHU', 'Bro_Structures_Ops', 'Bro_Structures_Rangers',
        'Bro_SH1', 'Bro_SH2', 'Bro_SH3', 'Bro_SH4', 'Bro_SH5',
        'Bro_Structures_Stripmall', 'Bro_Structures_Suburban', 'Bro_Structures_Suburban_Ranch', 'Bro_Structures_WH2'

        # RHICC (Rigid Hull Inflatable Commando Craft)
        'RHICC'

        # USAF Mod - Fighters (USAF Mod - Main is kept)
        'USAF_A10', 'USAF_A10_C',
        'USAF_F22', 'USAF_F22_C', 'USAF_F22_MFDMagazines',
        'USAF_F35A', 'USAF_F35A_C',
        'USAF_Fighters_Core'

        # FPV Drone Crocus Enhanced
        'ArmaFPV_Data', 'BOT_FPV_Enhanced'

        # AI Paths
        'RPG101_AIPaths'

        # Drongo's APS
        'drongosaps'

        # Client-side sound / effects mods (no placeable classes, dependency only)
        'jsrs2025_config_c'  # JSRS SOUNDMOD 2025
        'Blastcore_VEP'      # Blastcore VEP
    )

    AddonPrefixes = @(
        'AltMun_'           # Munitions Armoury
    )

    AddonSuffixes = @(
        '_AltMun'           # Munitions Armoury (e.g. A3_Static_F_Destroyer_Ship_Gun_01_AltMun)
    )

    AddonRenames = @{
        'ACV'               = 'Peral_ACV'                          # ACV (lordPeral)
    }

    Replace = @{
        # ACV (lordPeral) - classes renamed with the Peral_ prefix
        'ACV'               = 'Peral_ACV'
        'ACV_30'            = 'Peral_ACV_30'

        # USAF Mod - Fighters
        'USAF_A10'          = 'B_Plane_CAS_01_dynamicLoadout_F'   # A-164 Wipeout
        'USAF_F22'          = 'B_Plane_Fighter_01_F'              # F/A-181 Black Wasp II (Jets DLC)
        'USAF_F22_Heavy'    = 'B_Plane_Fighter_01_F'
        'USAF_F22_EWP_AA'   = 'B_Plane_Fighter_01_F'
        'USAF_F22_EWP_AG'   = 'B_Plane_Fighter_01_F'
        'USAF_F35A'         = 'B_Plane_Fighter_01_F'
        'USAF_F35A_LIGHT'   = 'B_Plane_Fighter_01_F'
        'USAF_F35A_STEALTH' = 'B_Plane_Fighter_01_Stealth_F'

        # RHICC
        'RHICC_MAIN'        = 'B_Boat_Armed_01_minigun_F'         # Speedboat Minigun
        'RHICC_GREEN'       = 'B_Boat_Armed_01_minigun_F'
        'RHICC_GREY'        = 'B_Boat_Armed_01_minigun_F'

        # FPV Drone Crocus Enhanced
        'B_Crocus_AT'       = 'B_UAV_01_F'                        # AR-2 Darter
        'B_Crocus_AP'       = 'B_UAV_01_F'
        'O_Crocus_AT'       = 'O_UAV_01_F'
        'O_Crocus_AP'       = 'O_UAV_01_F'
        'I_Crocus_AT'       = 'I_UAV_01_F'
        'I_Crocus_AP'       = 'I_UAV_01_F'
        'B_Crocus_AT_Bag'   = 'B_UAV_01_backpack_F'
        'B_Crocus_AP_Bag'   = 'B_UAV_01_backpack_F'
        'O_Crocus_AT_Bag'   = 'O_UAV_01_backpack_F'
        'O_Crocus_AP_Bag'   = 'O_UAV_01_backpack_F'
        'I_Crocus_AT_Bag'   = 'I_UAV_01_backpack_F'
        'I_Crocus_AP_Bag'   = 'I_UAV_01_backpack_F'
        'FPV_Retranslator'  = 'Land_SatelliteAntenna_01_F'

        # JCA P226 magazines (wrong 9x21 names -> real 9x19 classes)
        'JCA_15Rnd_9x21_P226_Mag'        = 'JCA_15Rnd_9x19_P226_Mag'
        'JCA_15Rnd_9x21_P226_Green_Mag'  = 'JCA_15Rnd_9x19_P226_Green_Mag'
        'JCA_15Rnd_9x21_P226_IR_Mag'     = 'JCA_15Rnd_9x19_P226_IR_Mag'
        'JCA_15Rnd_9x21_P226_Red_Mag'    = 'JCA_15Rnd_9x19_P226_Red_Mag'
        'JCA_15Rnd_9x21_P226_Yellow_Mag' = 'JCA_15Rnd_9x19_P226_Yellow_Mag'
    }

    RemoveClasses = @(
        # LHA (lordPeral)
        'Peral_LHA', 'LHA_Base', 'LHA_Bow', 'LHA_Med_1', 'LHA_Med_2', 'LHA_Med_3', 'LHA_Med_4', 'LHA_Aft',
        'LHA_house_1', 'LHA_house_2', 'LHA_hoist', 'LHA_HoistHelper', 'LHA_loading_ramp', 'LHA_Spawner_White_List'

        # USAF Mod - Fighters (internal / scope 1)
        'USAF_A10_canopy', 'USAF_A10_seat',
        'USAF_F22_canopy', 'USAF_F22_ejection_seat', 'usaf_f22_Wreck',
        'USAF_F35A_GPSTarget', 'USAF_F35A_canopy', 'USAF_F35A_ejection_seat', 'USAF_F35A_wreck'
    )

    RemovePrefixes = @(
        'Land_Bro_'         # Milsim Structures
        'Land_BroPFence_'   # Milsim Structures
        'Land_Washrack_'    # Milsim Structures
        'Land_RPG101_'      # AI Paths
        'AltMun_'           # Munitions Armoury (modules, goggles, grenades ...)
        'DAPS_'             # Drongo's APS (DAPS_AssignAPS / DAPS_Options modules)
    )

    RemoveSuffixes = @(
        '_AltMun'           # Munitions Armoury (e.g. SmallArms_AltMun, 40mmAA_Armour_AltMun)
    )

    ReportClasses = @(
        # USAF Mod - Fighters weapons / magazines
        'USAF_GAU8_GUN', 'USAF_GAU8_1150Rnd', 'USAF_Countermeasures_A10C',
        'USAF_M61A2', 'USAF_20mm_M61A2',
        'USAF_PylonRack_2Rnd_AIM9X', 'USAF_MISSILE_2Rnd_AIM9X_F22_R',
        'USAF_PylonRack_2Rnd_AIM120C', 'USAF_MISSILE_2Rnd_AIM120C_F22_R',
        'USAF_PylonRack_2Rnd_AIM120', 'USAF_MISSILE_2Rnd_AIM120_F22_R',
        'USAF_PylonRack_1Rnd_GBU32', 'USAF_PylonRack_4Rnd_GBU39', 'USAF_PylonRack_4Rnd_GBU53',
        'USAF_F35A_CANNON_W', 'USAF_F35A_CANNON_M', 'USAF_F35A_CMFlareLauncher'

        # RHICC weapons / magazines (vtx_* belong to the kept VTX mod)
        'RHICC_M240_Turret', 'RHICC_M240_Turret_2nd', 'RHICC_SmokeLauncher', 'RHICC_SmokeLauncherMag'
    )
}
