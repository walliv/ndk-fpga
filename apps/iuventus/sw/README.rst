.. README.rst: DMA Iuventus host-side test and measurement tooling
   Copyright (C) 2025 Universitaet Heidelberg, Institut fuer Technische Informatik (ZITI)
   Author(s): Vladislav Valek <vladislav.valek@stud.uni-heidelberg.de>
   SPDX-License-Identifier: CC-BY-4.0

==========================================
DMA Iuventus host-side tooling
==========================================

Scripts here drive the FPGA's USER_CORE test generator over ``nfb`` while ``fzc``
(``fpga_zero_copy``) holds the P2P NVMe queues open. ``fzc`` sets up the SQ/CQ and buffers and
enables the design; it does **not** generate traffic itself.

Prerequisites
=============

* A Python environment with ``nfb``, ``fdt``, ``numpy``, ``ofm`` and ``cocotbext.ofm``.
* ``fzc`` built from the SPDK checkout.
* The SSDs and the FPGA's PF1 bound to ``uio_pci_generic`` with bus-master set.
* For the stall profile (``--profile``): firmware built with **DIAG_EN**. Without it every profiling
  counter reads zero.

.. warning::

   Never run ``nfb-*`` / ``ndp-*`` tools with ``sudo`` -- they work as a normal user. ``sudo`` is
   only for ``setpci``, the uio binds, and ``fzc`` (SPDK hugepages).

.. warning::

   Stop ``fzc`` with **SIGINT only**. Any other kill can leave operations in flight whose pages are
   never freed; the design then cannot complete its stop sequence and needs a firmware reload.
   After a clean teardown the free-page counters should read full again.

Files
=====

``iuventus_rw_test.py``
    The main CLI. Read/write dispatch, the throughput sweep (``-t``), the latency measurement
    (``-l``), plots and tables.

``iuventus_reg_status.py``
    Register dump / status, including ``--rst``.

``integ_run.py``
    FPGA-driven SSD write/read-back integrity self-test.

``iuventus_groupby.py``
    The GROUP BY core: run control, the entries-per-second measurement, the reference model that
    checks the result table, and ``--debug`` register dumps.

Throughput
==========

The built-in sweep walks mode x addressing x request size (0..255 LBAs) in one invocation and is
the preferred entry point -- prefer it over ad-hoc scripts:

.. code-block:: bash

   # one fzc must already be running per queue
   python iuventus_rw_test.py -d 0 -t --queues 1 \
       --throughput-results-file ~/temp/throughput_q1.json

Every point is measured on a **contiguous** stream (``contig_test`` is set on both the read and
write paths). Setting it rounds every queue's sequential address up to a 4 KiB boundary, and random
addresses are always 4 KiB aligned, so a point whose request size is a multiple of 4 KiB never
straddles one of the SSD's 4 KiB mapping units. Plots are written to the current directory with a per-run timestamp, so repeated
sweeps accumulate instead of overwriting each other. Run into a scratch directory and promote only
the results worth keeping into ``doc/measurements/`` under the dated convention used there.

Replot an existing result set without touching hardware:

.. code-block:: bash

   python iuventus_rw_test.py -d 0 --throughput-from-file \
       --throughput-results-file ~/temp/throughput_q1.json

Latency
========

.. code-block:: bash

   python iuventus_rw_test.py -d 0 -l rd 2000 rand 7   # TYPE ITERATIONS ADDRESSING LBA_NUM

Latency mode drives **one command in flight** regardless of queue depth: ``LATENCY_METER`` pairs
starts to completions positionally and carries no tag, so any concurrency would pair a completion
with the wrong start. The generator is throttled by ``lat_meas_mode`` (TST_SEQ_RAND_SEL bit 4),
armed and confirmed before traffic starts and cleared afterwards. The queue itself stays at QD64;
only issue is serialised. This is therefore a QD1 latency figure and must not be compared against
the streaming throughput numbers above.

``ITERATIONS`` must be >= 1000.

Stall profile
=============

.. code-block:: bash

   python iuventus_rw_test.py -d 0 --profile --queues 1 \
       --profile-results-file ~/temp/profile_q1.json

The seven classes are ``DISP_SQ`` / ``ALLOC_WAIT`` / ``DISP_TAG`` / ``DATA_WAIT`` / ``BUSY`` /
``ALLOC_WR`` / ``ALLOC_RD_PEND``. They do **not** partition a cycle -- an idle cycle sets no bit --
so each percentage is a share of *elapsed* cycles (``TOTAL_CYCLES``, ``0x158``, read over the same
window) and ``idle`` is the unclassified remainder. Every row also carries the raw cycle counts it
was computed from, so a point built out of eight classified cycles reads as eight cycles instead of
as a full-looking breakdown.

The three allocator classes name the blocked side: ``ALLOC_WAIT`` (``0x0AC``) is a read waiting on
the read allocator, ``ALLOC_WR`` (``0x170``) a write blocked on the write allocator, and
``ALLOC_RD_PEND`` (``0x178``) an accepted read parked waiting on the read allocator. See the DMA
core's own documentation for what each class means internally.

``DATA_WAIT`` is reachable only on the write path, so a read-only workload must show it at zero. It
counts cycles in which nothing but the data of already accepted writes is awaited, so a saturated
write point, which always has another request pending, can show it near zero.

GROUP BY
========

``iuventus_groupby.py`` drives the GROUP BY user core, which reads 16 B ``{key, value}`` records
from the drives and sums the values per key in fabric. The result table is written back to a drive;
the host never carries a record.

.. code-block:: bash

   # one fzc must already be running per drive
   python iuventus_groupby.py -d 0 --queues 4 -n 4096 \
       --in-lba 0 --out-lba 0x100000 --seed 1 --seed 2 --seed 3 --seed 4

``-n`` is **per queue**: every enabled queue sweeps that many sectors on its own drive, so the
record total is ``queues x sectors x 32``. ``--queues N`` sets ``QID_MASK`` to ``(1 << N) - 1``,
and one queue pair per drive is checked before the run -- two pairs on one drive make every
per-queue figure stop attributing to a device.

Rate
----

The rate reported is **eps**, aggregated records per second, taken entirely from the core's own
event counter: ``EVCR_TOTAL_EVENTS / (EVCR_TOTAL_CYCLES * 4 ns)``. The event counter is fed by the
same condition that advances ``REC_CNT``, so events are records rather than bus beats. No host
clock takes part in the number, and a sleep in this script is only ever a settle delay.

Sweep the read-command size and plot it, then replot without touching hardware:

.. code-block:: bash

   python iuventus_groupby.py -d 0 --queues 4 --sweep \
       --results-file ~/temp/groupby_q4.json
   python iuventus_groupby.py --from-file --results-file ~/temp/groupby_q4.json

Getting records onto the drives
-------------------------------

Two patterns are supported, and each has a matching reference model:

``--fill``
    The core writes its own pattern (``key = index mod GROUPS``, ``value = key + 1``) over the
    input range. It writes through ``--out-qid`` only, so it stages **one** drive.

``--seed S``
    The records were written by the host-side filler. Record *i* of a drive seeded ``S`` is
    ``key = splitmix64(S, 2i) % 16384``, ``value = splitmix64(S, 2i + 1)``; the filler implements
    the identical function, which is transcribed in C in ``splitmix64()``'s docstring. Repeat
    ``--seed`` once per queue, or give one seed shared by every drive.

Pass ``--result-file`` with a raw dump of the result sectors to compare the sums themselves
against the reference; without it only ``REC_CNT`` and ``OOR_CNT`` are checked.

When a run does not finish
--------------------------

A run that overruns ``--timeout`` is ended with ``ABORT``, so the core returns to a settled state
and the counters can still be read -- the card does not need a reload. A run aborted mid-read
leaves the read path owed one completion, so stop ``fzc`` with SIGINT before trusting the next
run's totals.

``--debug`` dumps every register with the packed fields decoded, including ``ERR_INFO`` (the first
failing completion's code, direction and queue) and the per-queue progress block. It works whether
or not the design is up.

Sweeping several SSD counts
===========================

Bring up one ``fzc`` per SSD, then pass ``--queues N``. Repeat per SSD count, tearing ``fzc`` down
with SIGINT in between. ``-t`` and ``--profile`` both take ``--queues``.

.. note::

   The ``-t`` sweep walks 9 request sizes x 2 modes x 2 addressings, so it takes minutes per SSD
   count. If you wrap it in a timeout, make it generous -- a short one truncates the sweep silently
   and leaves a partial dataset that still looks like a successful run.

Files on the exFAT volume
=========================

``exfat_layer/`` holds the host library that owns the exFAT metadata of the RAID0 volume ``fzc -S``
exposes, the ``iuv-exfat`` command line tool, and ``iuv-fs``, a FUSE daemon that mounts the volume
so ordinary tools work on it and runs file shell jobs through a control file. Build them with CMake;
``iuv-fs`` needs libfuse 3.12 or newer, the card access needs libnfb.

.. code-block:: bash

   iuv-fs --drives 4 --card /dev/nfb1 /dev/ublkb8 /mnt/iuv
   mkdir /mnt/iuv/in /mnt/iuv/out
   cp data.bin /mnt/iuv/in/
   echo "run --fill-bytes 1048576 /out/a.bin /in/data.bin" > /mnt/iuv/.iuv-job
   cat /mnt/iuv/.iuv-job              # the job report
   sha256sum /mnt/iuv/out/a.bin
   fusermount3 -u /mnt/iuv

A line written to ``.iuv-job`` takes the ``iuv-exfat run`` arguments without ``--card``; the write
returns once the job has finished and fails with EIO when it failed. Without ``--card`` the jobs run
on the library's software model. The outputs are visible, with their final size, as soon as the
write returns. One job runs at a time, and the files it reads or writes cannot be changed or removed
while it runs.

Behaviour that differs from a kernel file system:

* There are no links, owners or modes; names compare case-insensitively.
* A closed file, a rename or a removal becomes durable with the next commit, within 100 ms;
  ``fsync`` of any file or directory commits at once. A crash before it leaves either the old or the
  new state.
* A file unlinked while open moves to a hidden name in the root until its last close. Its handles
  keep working, except ``fstat``, which fails with ESTALE. Root names starting with
  ``.iuv-fs-unlinked-`` are reserved for this and refused with EPERM.
* Freed clusters are not discarded unless the daemon runs with ``--discard``.
* ``--direct-io`` bypasses the kernel page cache for every file.
* A volume left dirty by a crash mounts only with ``--recover``, which deletes unfinished outputs
  and finishes renames cut off before their commit.
* A commit that fails part-way (an I/O error) makes every later change fail with EIO, writes and
  ``fsync`` of files already open included, and is logged to syslog. A rename, create or directory
  change that fails part-way makes every later change to the volume fail with EIO. Either way,
  unmount and mount again with ``--recover``.
* Never mount the volume with the kernel's exFAT driver while ``iuv-fs`` has it mounted.

Reading device state
====================

``iuventus_reg_access.py`` (``DMAIuventusRegAccess``) is the supported way to read the IP's
counters -- prefer it over raw ``nfb-bus`` offsets. Beyond the completion counters it exposes
``rd_pages_free`` / ``wr_pages_free``, ``drain_admit`` / ``drain_fence_wait`` / ``drain_hbm_wait``,
and ``fence_clip`` / ``fence_afull_cycles``.

Those diagnose a drain-fence wedge; see the DMA core's own documentation for the diagnostic
recipe. ``rd_pages_free`` at 0 on its own is normal under load.

Generating the documentation plots
==================================

``doc/measurements/`` holds dated PNG + RST pairs and the scripts that render them
(``plot_throughput.py``, ``plot_lba_sweep.py``, ``plot_stall_profile.py``). Each has a ``DATE`` and
a ``DATA`` block near the top: paste in the new numbers, update ``DATE`` and ``CONFIG``, run it,
and keep the previous dated files so runs stay comparable.

State the firmware configuration in ``CONFIG``. Results from the URAM and HBM buffer builds are
**not** interchangeable, and consecutive dates otherwise read as a progression when they are
measuring different designs.
