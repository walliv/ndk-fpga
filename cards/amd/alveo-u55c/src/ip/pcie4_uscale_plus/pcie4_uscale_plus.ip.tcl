# pcie4_uscale_plus.ip.tcl: generation script for the PCIe IP
# Copyright 2026 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
# Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
#
# SPDX-License-Identifier: Apache-2.0

array set PARAMS $IP_PARAMS_L

set IP_COMP_NAME $PARAMS(IP_COMP_NAME)
if {[get_ips -quiet $IP_COMP_NAME] eq ""} {
    if {$PARAMS(IP_GEN_FILES) eq true} {
        create_ip -name pcie4c_uscale_plus -vendor xilinx.com -library ip -module_name $IP_COMP_NAME -dir $PARAMS(IP_BUILD_DIR) -force
    } else {
        create_ip -name pcie4c_uscale_plus -vendor xilinx.com -library ip -module_name $IP_COMP_NAME -dir $PARAMS(IP_BUILD_DIR)
    }
}

# Figure out if the name of the instance of the IP contains the index on its last character
set name_parts [split $IP_COMP_NAME _]
set last_part [lindex $name_parts end]
if {[string is integer -strict $last_part]} {
    set endpoint_idx $last_part
} else {
    set endpoint_idx 0
}

puts "Creating PCIe endpoint with index $endpoint_idx"

set IP [get_ips $IP_COMP_NAME]

# ==============================================================================
# general settings for each card
# ==============================================================================

set VENDOR_ID {18ec}
# Every endpoint's PF0 is c000: the nfb driver binds each and joins them into one card by their serial (CARD_ID).
set PF0_DEVICE_ID {c000}

# ==============================================================================
# common properties they should be the same for all cards
# ==============================================================================

set config_list [list \
    CONFIG.ext_pcie_cfg_space_enabled {true} \
    CONFIG.extended_tag_field {true} \
    CONFIG.plltype {QPLL0} \
    CONFIG.axisten_freq {250} \
    CONFIG.AXISTEN_IF_ENABLE_CLIENT_TAG {true} \
    CONFIG.pf0_dev_cap_max_payload {1024_bytes} \
    CONFIG.PF0_Use_Class_Code_Lookup_Assistant {false} \
    CONFIG.PF0_CLASS_CODE {020000} \
    CONFIG.MSI_X_OPTIONS {None} \
    CONFIG.mode_selection {Advanced} \
    CONFIG.pf0_msix_enabled {false} \
    CONFIG.pf0_bar0_64bit {true} \
    CONFIG.pf0_bar0_prefetchable {false} \
    CONFIG.pf0_bar0_scale {Megabytes} \
    CONFIG.pf0_bar0_size {64} \
    CONFIG.pf0_bar2_64bit {true} \
    CONFIG.pf0_bar2_prefetchable {false} \
    CONFIG.pf0_bar2_enabled {true} \
    CONFIG.pf0_bar2_scale {Megabytes} \
    CONFIG.pf0_bar2_size {16} \
    CONFIG.pf0_rbar_cap_bar0 {0xffffffffffff} \
    CONFIG.pf0_dsn_enabled {true} \
    CONFIG.PF0_MSIX_CAP_PBA_BIR {BAR_1:0} \
    CONFIG.PF0_MSIX_CAP_TABLE_BIR {BAR_1:0} \
    CONFIG.type1_membase_memlimit_enable {Disabled} \
    CONFIG.type1_prefetchable_membase_memlimit {Disabled} \
    CONFIG.cfg_ctl_if {true} \
    CONFIG.cfg_fc_if {true} \
    CONFIG.cfg_mgmt_if {false} \
    CONFIG.cfg_pm_if {false} \
    CONFIG.cfg_tx_msg_if {false} \
    CONFIG.rcv_msg_if {false} \
    CONFIG.tx_fc_if {false} \
    CONFIG.pf0_msi_enabled {false} \
]

if {$PARAMS(PCIE_GEN) == 3} {
    lappend config_list CONFIG.PL_LINK_CAP_MAX_LINK_SPEED {8.0_GT/s}
} else {
    lappend config_list CONFIG.PL_LINK_CAP_MAX_LINK_SPEED {16.0_GT/s}
}

if {$PARAMS(PCIE_ENDPOINT_MODE) == 2 && $PARAMS(PCIE_GEN) == 3} {
    # x8_low_latency properties
    lappend config_list \
        CONFIG.pcie_blk_locn {X1Y1} \
        CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X8} \
        CONFIG.axisten_if_width {256_bit} \
        CONFIG.coreclk_freq {500}
} elseif {$PARAMS(PCIE_ENDPOINT_MODE) == 3} {
    # x4 endpoint (256-bit non-straddle AXI interface; IS_FULL_EP=false in pcie_core_usp for this mode)
    lappend config_list \
        CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X4} \
        CONFIG.pcie_blk_locn {X1Y0} \
        CONFIG.axisten_if_width {256_bit}
} else {
    if {$PARAMS(PCIE_ENDPOINT_MODE) == 1} {
        if {$endpoint_idx == 0} {
            lappend config_list CONFIG.pcie_blk_locn {X1Y1}
        } else {
            lappend config_list CONFIG.pcie_blk_locn {X1Y0}
        }

        lappend config_list CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X8}
    } elseif {$PARAMS(PCIE_ENDPOINT_MODE) == 2} {
        lappend config_list \
            CONFIG.pcie_blk_locn {X1Y1} \
            CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X8}
    } else {
        lappend config_list \
            CONFIG.pcie_blk_locn {X1Y1} \
            CONFIG.PL_LINK_CAP_MAX_LINK_WIDTH {X16}
    }

    # 512-bit properties
    lappend config_list \
        CONFIG.AXISTEN_IF_EXT_512_CQ_STRADDLE {true} \
        CONFIG.AXISTEN_IF_EXT_512_CC_STRADDLE {true} \
        CONFIG.AXISTEN_IF_EXT_512_RC_4TLP_STRADDLE {true} \
        CONFIG.AXISTEN_IF_EXT_512_RQ_STRADDLE {true} \
        CONFIG.axisten_if_width {512_bit}
}

# DMA Hyperion (type 6): PF0 BAR2 is a 64-bit prefetchable 16 GB window for direct HBM writes, prefetchable to sit above
# 4 GB. H2C writes each TLP as one AXI3 burst of up to 16 beats, which a 256 B payload always fits.
if {$PARAMS(DMA_TYPE) == 6} {
    lappend config_list \
        CONFIG.pf0_dev_cap_max_payload {256_bytes} \
        CONFIG.pf0_bar2_enabled {true} \
        CONFIG.pf0_bar2_64bit {true} \
        CONFIG.pf0_bar2_prefetchable {true} \
        CONFIG.pf0_bar2_size {16} \
        CONFIG.pf0_bar2_scale {Gigabytes}
}

# DMA Iuventus peer apertures on PF1, indexed and sized to match iuventus_bar_map_pkg.vhd and
# iuventus_sizing_pkg.vhd, or address masking truncates. Data apertures are 64-bit and take two
# slots each; 32-bit would force 2 GiB below 4 GiB.
if {$PARAMS(DMA_TYPE) == 5} {
    # Each endpoint's SQ/CQ BAR holds only its own NUM_QUEUES(4)/PCIE_ENDPOINTS queue pages of 4 KiB.
    set QUEUE_BAR_KIB [expr {16 / $PARAMS(PCIE_ENDPOINTS)}]
    # Endpoint 0 keeps c020; endpoint 1's PF1 (its own data function) gets a distinct ID so the
    # two peer BARs never look like the same device to anything enumerating both endpoints.
    if {$endpoint_idx == 1} {
        set PF1_DEVICE_ID {c022}
    } else {
        set PF1_DEVICE_ID {c020}
    }

    lappend config_list \
        CONFIG.TL_PF_ENABLE_REG {2} \
        CONFIG.copy_pf0 {false} \
        CONFIG.PF1_DEVICE_ID [subst $PF1_DEVICE_ID] \
        CONFIG.PF1_SUBSYSTEM_ID [subst $PF1_DEVICE_ID] \
        CONFIG.pf1_bar0_size [subst $QUEUE_BAR_KIB] \
        CONFIG.pf1_bar0_64bit {false} \
        CONFIG.pf1_bar0_scale {Kilobytes} \
        CONFIG.pf1_bar1_enabled {true} \
        CONFIG.pf1_bar1_size [subst $QUEUE_BAR_KIB] \
        CONFIG.pf1_bar1_64bit {false} \
        CONFIG.pf1_bar1_scale {Kilobytes} \
        CONFIG.pf1_bar2_enabled {true} \
        CONFIG.pf1_bar2_size {1} \
        CONFIG.pf1_bar2_64bit {true} \
        CONFIG.pf1_bar2_prefetchable {true} \
        CONFIG.pf1_bar2_scale {Gigabytes} \
        CONFIG.pf1_bar4_enabled {true} \
        CONFIG.pf1_bar4_size {1} \
        CONFIG.pf1_bar4_64bit {true} \
        CONFIG.pf1_bar4_prefetchable {true} \
        CONFIG.pf1_bar4_scale {Gigabytes} \
        CONFIG.pf1_base_class_menu {Memory_controller} \
        CONFIG.pf1_class_code_interface {00} \
        CONFIG.pf1_sub_class_interface_menu {Other_memory_controller} \
        CONFIG.pf1_msi_enabled {false} \
        CONFIG.pf1_msix_enabled {false}
}

# set PCIE IDs, must be in last set_property
lappend config_list \
    CONFIG.PF0_DEVICE_ID [subst $PF0_DEVICE_ID] \
    CONFIG.PF0_SUBSYSTEM_ID [subst $PF0_DEVICE_ID] \
    CONFIG.PF0_SUBSYSTEM_VENDOR_ID [subst $VENDOR_ID] \
    CONFIG.vendor_id [subst $VENDOR_ID]

set_property -dict $config_list $IP
