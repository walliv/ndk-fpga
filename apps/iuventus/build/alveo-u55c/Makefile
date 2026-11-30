# Makefile: Makefile for build the whole card design
# Copyright 2026 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
# Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
#
# SPDX-License-Identifier: Apache-2.0

# NOTE: Usage of the configuration parameters in this file is described
# in the Parametrization section of the NDK-CORE documentation.

# Set path to top-level of NDK-FPGA repository
CORE_BASE=../../../../core
CARD_BASE:=$(dir $(lastword $(MAKEFILE_LIST)))
APP_CONF=app_conf.tcl

PCIE_CONF=1xGen4x8
DMA_TYPE=5
# USER_CORE architecture: TEST (traffic generator plus integrity checker), GROUPBY (streaming
# aggregation engine) or FILE (file shell on HBM port 0), e.g. `make USR_CORE_ARCH=GROUPBY`.
USR_CORE_ARCH?=TEST
# 1 builds the TEST core's line-rate read-data checker (app_conf.tcl reads it from the
# environment, like CQ_SINK), e.g. `make USR_DATA_CHECK=1`.
export USR_DATA_CHECK?=0
# 1 builds the TEST core's read-latency histogram (percentiles), e.g. `make USR_LAT_HIST=1`.
export USR_LAT_HIST?=0
# 1 builds the DMA's drive-less loopback (measurement image only), e.g. `make DMA_LOOPBACK=1`.
export DMA_LOOPBACK?=0

USER_ENV?=

OUTPUT_NAME=alveo-u55c-iuventus-pcie$(PCIE_CONF)

.PHONY: all

all: build

include $(CORE_BASE)/core.mk
