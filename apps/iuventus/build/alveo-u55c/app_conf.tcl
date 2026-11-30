# app_conf.tcl: User parameters for AMD Alveo U55C Card
# Copyright 2026 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
# Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
#
# SPDX-License-Identifier: Apache-2.0

# ---- PCIe parameters, overridable from the Makefile ----
# Supported (PCIE_GEN, PCIE_ENDPOINT_MODE) for this card: Gen3 x16 = (3,0) default; Gen4 x8x8 =
# (4,1); Gen3 x8 = (3,2);
set PCIE_CONF "1xGen3x16"
if { [info exist env(PCIE_CONF)] } {
    set PCIE_CONF $env(PCIE_CONF)
}

# Parsing PCIE_CONF string to list of parameters
set pcie_conf_list [ParsePcieConf $PCIE_CONF]

# PCIe Generation:
# 3 = PCIe Gen3
# 4 = PCIe Gen4
set PCIE_GEN           [lindex $pcie_conf_list 1]
# PCIe endpoints:
# 1 = 1 PCIe endpints
# 2 = 2 PCIe endpints
set PCIE_ENDPOINTS     [lindex $pcie_conf_list 0]
# PCIe endpoint mode:
# 0 = 1x16 lanes
# 1 = 2x8  lanes (bifurcation)
# 2 = 1x8  lanes
set PCIE_ENDPOINT_MODE [lindex $pcie_conf_list 2]

# ---- Other parameters ----
# Read before PROJECT_NAME, which carries it: nfb-info reports the name and the flash procedure
# identifies a card by it, so two architectures must not share one.
set USR_CORE_ARCH $env(USR_CORE_ARCH)

set PROJECT_NAME "IUVENTUS_$USR_CORE_ARCH"
set PROJECT_VARIANT "$PCIE_CONF"
set PROJECT_VERSION [exec cat ../../../../VERSION]

# Enables debug probes and counters in the PCIe Module (PCIe Core arch: USP and P-Tile and PCIe Ctrl)
set PCIE_DEBUG_ENABLE false

# Build with no DMA: each endpoint's CQ stream feeds a never-backpressuring speed meter, which
# counts the PCIe path's raw peer-to-peer write bandwidth rather than what a consumer absorbs.
set CQ_SINK false
if { [info exist env(CQ_SINK)] && $env(CQ_SINK) != 0 } {
    set CQ_SINK true
}

# Build the TEST user core's line-rate read-data checker and pattern-mode writes (USER_CORE's
# DATA_CHECK generic); without it the checker's registers read 0xCAFEBABE.
set USR_DATA_CHECK false
if { [info exist env(USR_DATA_CHECK)] && [string is true -strict $env(USR_DATA_CHECK)] } {
    set USR_DATA_CHECK true
}

# Build the TEST user core's read-latency histogram (USER_CORE's LAT_HIST_EN generic); without it
# the latency meter reports min/avg/max only and no percentiles.
set USR_LAT_HIST false
if { [info exist env(USR_LAT_HIST)] && $env(USR_LAT_HIST) != 0 } {
    set USR_LAT_HIST true
}

# Measurement only: DMA_IUVENTUS's drive-less loopback (LOOPBACK_EN), a fake drive per queue in the
# card answers every command and no doorbell leaves on PCIe.
set DMA_LOOPBACK false
if { [info exist env(DMA_LOOPBACK)] && $env(DMA_LOOPBACK) != 0 } {
    set DMA_LOOPBACK true
}

# ------------------------------------------------------------------------------
# Constant parameters (do not change)
# ------------------------------------------------------------------------------
set DMA_TYPE 5

set CARD_NAME "ALVEO_U55C"
# Achitecture of Clock generator
set CLOCK_GEN_ARCH "USP"
# Achitecture of PCIe module
set PCIE_MOD_ARCH "USP_PCIE4C"
# Achitecture of SDM/SYSMON module
set SDM_SYSMON_ARCH "USP_IDCOMP"
# Boot controller type
set BOOT_TYPE 1

# Build identification (generated automatically by default)
set BUILD_TIME [format "%d" [clock seconds]]
set BUILD_UID  [format "%d" [exec id -u]]

set PCIE_LANES 16
if {$PCIE_ENDPOINT_MODE == 2} {
    set PCIE_LANES 8
} elseif {$PCIE_ENDPOINT_MODE == 3} {
    set PCIE_LANES 4
}

# ------------------------------------------------------------------------------
# Checking of parameter compatibility
# ------------------------------------------------------------------------------

if {!(($PCIE_ENDPOINTS == 1 && $PCIE_GEN == 3 && $PCIE_ENDPOINT_MODE == 0) ||
      ($PCIE_ENDPOINTS == 1 && $PCIE_GEN == 3 && $PCIE_ENDPOINT_MODE == 2) ||
      ($PCIE_ENDPOINTS == 1 && $PCIE_GEN == 4 && $PCIE_ENDPOINT_MODE == 2) ||
      ($PCIE_ENDPOINTS == 2 && $PCIE_GEN == 4 && $PCIE_ENDPOINT_MODE == 1)) } {
    error "Incompatible PCIe configuration: PCIE_ENDPOINTS = $PCIE_ENDPOINTS, PCIE_GEN = $PCIE_GEN, PCIE_ENDPOINT_MODE = $PCIE_ENDPOINT_MODE!
Allowed PCIe configurations:
- 1xGen3x16  -- PCIE_GEN=3, PCIE_ENDPOINTS=1, PCIE_ENDPOINT_MODE=0
- 1xGen3x8LL -- PCIE_GEN=3, PCIE_ENDPOINTS=1, PCIE_ENDPOINT_MODE=2
- 2xGen4x8x8 -- PCIE_GEN=4, PCIE_ENDPOINTS=2, PCIE_ENDPOINT_MODE=1"
}

VhdlPkgProjectText $PROJECT_NAME

VhdlPkgStr PCIE_MOD_ARCH            $PCIE_MOD_ARCH
VhdlPkgInt PCIE_LANES               $PCIE_LANES
VhdlPkgInt PCIE_GEN                 $PCIE_GEN
VhdlPkgInt PCIE_ENDPOINTS           $PCIE_ENDPOINTS
VhdlPkgInt PCIE_ENDPOINT_MODE       $PCIE_ENDPOINT_MODE
VhdlPkgBool PCIE_CORE_DEBUG_ENABLE  $PCIE_DEBUG_ENABLE
VhdlPkgBool PCIE_CTRL_DEBUG_ENABLE  $PCIE_DEBUG_ENABLE
VhdlPkgBool CQ_SINK                 $CQ_SINK
VhdlPkgBool USR_DATA_CHECK          $USR_DATA_CHECK
VhdlPkgBool USR_LAT_HIST            $USR_LAT_HIST
VhdlPkgBool DMA_LOOPBACK            $DMA_LOOPBACK