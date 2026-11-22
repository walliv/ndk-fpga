# cocotb_lat_hist.py: USER_CORE (TEST) elaborated with LAT_HIST_EN: the read-latency histogram
# Copyright (C) 2026 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
# Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
#
# SPDX-License-Identifier: Apache-2.0
"""A QD1 read-latency run through the software's own latency mode; the bench times every operation
itself and predicts each histogram box the software reads back over MI."""

import os
import random
from collections import Counter

import cocotb
from cocotb.triggers import RisingEdge, ReadOnly

from cocotb_test import IuventusUserCoreNfbDevice, IuventusTest, _case_latency_qd1, e

assert os.environ.get("LAT_HIST_EN", "0") == "1", "elaborate with LAT_HIST_EN=true (make test-lat-hist)"

# DATA_LOGGER at MI 0x200 (user_core_test_arch.vhd's MI_SPLIT_BASES); registers and statistic ids
# as ofm's DataLogger uses them.
DLOG_BASE = 0x200
REG_CTRL, REG_STATS, REG_INDEX, REG_SLICE, REG_HIST, REG_VALUE = 0, 4, 8, 12, 16, 20
ID_VALUE_WIDTH, ID_VALUE_EN, ID_HIST_BOX_CNT, ID_HIST_BOX_WIDTH, ID_VALUE_MIN, ID_VALUE_MAX, ID_VALUE_HIST = \
    6, 7, 9, 10, 14, 15, 17
BIT_HIST_EN = 3

# What calam_graph's percentiles need: 22-bit latencies (~16 ms at 250 MHz) over 2**15 boxes.
VALUE_WIDTH = 22
BOX_CNT = 2**15
BOX_SHIFT = VALUE_WIDTH - 15


async def _stat(dev, stat, hist_addr=None):
    mi = dev.mi[0]
    regs = [(REG_STATS, stat), (REG_INDEX, 0), (REG_SLICE, 0)]
    if hist_addr is not None:
        regs.append((REG_HIST, hist_addr))
    for reg, val in regs:
        await mi.write(DLOG_BASE + reg, val.to_bytes(4, "little"))
    return await mi.read32(DLOG_BASE + REG_VALUE)


@cocotb.test(timeout_time=3000, timeout_unit="us")
async def test_latency_histogram(dut):
    dev = IuventusUserCoreNfbDevice(dut)
    await dev.init()
    test = await e(lambda: IuventusTest(dev=dev.nfb, index=0))()
    await dev._reset()
    dev.dma_model.reset()

    # The histogram clears box by box after reset and MI stalls until it is done, so this read
    # returns only once the logger can count.
    await dev.mi[0].read32(DLOG_BASE + REG_CTRL)

    assert (await _stat(dev, ID_VALUE_EN) >> BIT_HIST_EN) & 1, "histogram not built"
    assert await _stat(dev, ID_VALUE_WIDTH) == VALUE_WIDTH
    assert await _stat(dev, ID_HIST_BOX_CNT) == BOX_CNT
    assert await _stat(dev, ID_HIST_BOX_WIDTH) == 32

    # Monitor: the bench's own cycle count from each issue to its completion (QD1, so they pair in
    # order), next to the value the meter hands the logger.
    timed, metered = [], []

    async def monitor():
        cyc, starts = 0, []
        while True:
            await RisingEdge(dut.DMA_CLK)
            await ReadOnly()
            cyc += 1
            if int(dut.lat_start_event_s.value):
                starts.append(cyc)
                # A fresh model delay per read spreads the latencies over many boxes.
                dev.dma_model.rd_latency_cycles = random.randint(0, 1500)
            if int(dut.core_op_stat_vld.value) and starts:
                timed.append(cyc - starts.pop(0))
            if int(dut.lat_meas_val_vld.value):
                metered.append(int(dut.lat_meas_val.value) & (2**VALUE_WIDTH - 1))
    mon = cocotb.start_soon(monitor())
    await _case_latency_qd1(dut, dev, test, mode="rd")
    mon.cancel()

    assert metered, "no latency reached the logger"
    assert len(timed) == len(metered), f"{len(timed)} operations timed, {len(metered)} metered"
    offsets = {m - t for m, t in zip(metered, timed)}
    assert len(offsets) == 1, f"meter disagrees with the bench's own timing: offsets {offsets}"

    # Model: each latency lands in box value >> BOX_SHIFT.
    exp = Counter(v >> BOX_SHIFT for v in metered)
    assert await _stat(dev, ID_VALUE_MIN) == min(metered)
    assert await _stat(dev, ID_VALUE_MAX) == max(metered)
    # Every box up to past the largest expected one, so a misplaced sample shows up as a mismatch.
    got = {b: await _stat(dev, ID_VALUE_HIST, hist_addr=b) for b in range(max(exp) + 9)}
    bad = {b: (got[b], exp.get(b, 0)) for b in got if got[b] != exp.get(b, 0)}
    assert not bad, f"histogram boxes (read, expected) differ: {bad}"
    cocotb.log.info(f"{len(metered)} latencies {sorted(metered)} cycles in boxes {dict(exp)}")
