# Upgrading rrdtool: 1.2.30 to 1.11.0

Study of 2026-11-08, for the maintainer's decision. Nothing is built, no patch is written.

**Follow-up**: route 1 is chosen. Recipe patch 0049 applies it (batch 15, see `fabrication.md`), and P1 of
`essais/tiers.py` tests Zimbra's calls. The format test was run in a jammy container on 2026-11-09, and gives 13
checks that pass:
- 1.11.0 reads a file written by 1.2.30, with the same results;
- 1.2.30 reads a file written by 1.11.0;
- both write format `0003`.

rrdtool 1.2.30 dates from 2009. No known advisory reaches it in Zimbra, since nobody calls the graphing part
("Family 5" of the third-party inventory). But it is seventeen years behind, and it pulls in libart, which GNOME no
longer publishes.

**Sources**:
- the 1.2.30 archive (`oss.oetiker.ch`, the recipe's address) and the 1.11.0 sources at tag `v1.11.0` of
  `github.com/oetiker/rrdtool-1.x`, read without being built;
- the `thirdparty/rrdtool` recipe of our series;
- zmlogger and zmrrdfetch (zm-core-utils 10.1.21), and `Zimbra/Mon/LoggerSchema.pm` (zm-build 10.1.21);
- the dependencies and links of the 1010 repository (`dependances-tiers.md`);
- the jammy and noble Contents (snapshot 20261101).

## In short

- **The version**: 1.11.0, of 2026-08-07.
- **The soname**: librrd.so.2 and librrd_th.so.2 give way to a single librrd.so.8. Only the recipe's packages link
  it: no other recipe needs rebuilding.
- **Graphing**: since 1.3, rrdtool draws with cairo and pango, no longer with libart. But Zimbra never calls
  `graph`. Built without it (`--disable-rrd_graph`), rrdtool needs only glib. In all cases, libart, libpng and
  freetype have no consumer left.
- **zmlogger and zmrrdfetch**: `create`, `update`, `info`, `fetch` and `error` keep their arguments and results, and
  `rra[N].pdp_per_row` still exists. Nothing needs changing, which tests will have to confirm.
- **The RRD format**: what zmlogger creates is format `0003` in both versions, and 1.11.0 reads old files as they
  are. There is no conversion at upgrade, and rolling back remains possible.
- **The cost**: one recipe changed (rrdtool), three that become useless (libart, libpng, freetype), and no rebuild
  elsewhere.

## The version

| Version | Date | Where |
|---|---|---|
| 1.2.30 | 2009 | ours |
| 1.7.2 | 2019-05-27 | Debian bookworm and trixie. Ubuntu jammy and noble ship `librrd.so.8.2.1`, of the same series |
| 1.8.0 | 2022-03-14 | |
| 1.9.0 | 2024-07-29 | Debian sid |
| 1.10.0 to 1.10.3 | 2026-05-19 to 2026-05-25 | |
| **1.11.0** | **2026-08-07** | the latest |

We take 1.11.0: it is the latest, it is more than eight days old, and the 1.10 and 1.11 series mostly fix hardening
(guards against overflows in graph, xport, rrdcached and rrd_diff).
- The notes from 1.8 to 1.11 announce no break in what Zimbra calls.
- 1.9 adds the choice of locking (`RRD_LOCKING`). The default, `try`, is the old behavior.
- The archive is published only as a file attached to the GitHub release (`rrdtool-1.11.0.tar.gz`, 2,994,499
  bytes), without a signature. Its SHA-256 must be pinned in `outils/miroir/fichiers.json`, like the other sources
  taken from GitHub.

## The soname

| | 1.2.30 | 1.11.0 |
|---|---|---|
| librrd | `-version-info 2:15:0`, that is `librrd.so.2` | `LIBVERS=11:0:3`, that is `librrd.so.8` (8.3.0) |
| librrd_th | `-version-info 2:13:0`, that is `librrd_th.so.2` | absent: librrd is thread-safe |

According to the survey of the 1010 repository, librrd has only two consumers, both of the same recipe:
- the zimbra-rrdtool commands, which depend on zimbra-rrdtool-lib `(=)`;
- `RRDs.so`, the Perl module, in zimbra-rrdtool-lib itself.

The shlibs becomes `librrd 8`, without the `librrd_th` line. The package keeps its name, as Zimbra's way requires.
The upgrade replaces both packages together, because of the `(=)`.

## Graphing: cairo and pango in place of libart

**In 1.2.30**, graphing goes through libart, libpng and freetype: these are our recipes zimbra-libart, zimbra-libpng
and zimbra-freetype. According to the survey, zimbra-rrdtool-lib is their only consumer, and no other recipe needs
them at build time.

**In 1.11.0**, configure looks for some libraries only with graphing enabled:

| Library | Minimum version | When |
|---|---|---|
| pangocairo | 1.28.4 | graphing only |
| gobject | 2.58.1 | graphing only |
| libpng | 1.4.8 | graphing only |
| glib-2.0 | 2.28.7 | always |
| libxml2 | 2.7.8 | `rrd_restore` only |

**Zimbra never calls `graph`.** zmlogger calls `create` and `update`, zmrrdfetch `info` and `fetch`. `rrdcgi` is
shipped, and nothing serves it.

**Route 1, without graphing (recommended)**:
- `--disable-rrd_graph` (which also turns off rrdcgi), `--disable-rrd_restore` and `--disable-rrdcached`, as well as
  the documents, the examples and the bindings other than Perl;
- only one dependency remains, Ubuntu's glib (`libglib2.0-0`, `libglib2.0-0t64` on noble);
- **to check at build time**:
  - `RRDs.xs` guards `graph` and `graphv` with `HAVE_RRD_GRAPH`, but not `xport` or `restore`;
  - yet librrd then provides neither: `rrd_xport.c` is compiled only with graphing, and `rrd_restore.c` only with
    restore;
  - `RRDs.so` should load, since Perl binds symbols at the first call, and only `RRDs::xport` and `RRDs::restore`
    would fail. Zimbra calls neither;
  - otherwise, a short patch of `RRDs.xs` guards them the same way. The build and the tests will tell.

**Route 2, with graphing**:
- cairo, pango and glib in `-dev` form are needed from Ubuntu to build;
- libxml2 is also needed, ours or Ubuntu's, if restore is kept;
- on each server, this installs libcairo2, libpango-1.0-0 and libpangocairo-1.0-0, with their dependencies
  (fontconfig, harfbuzz, pixman, X11 client libraries), for a function that nobody calls.

**A route 3, ruled out**: taking Ubuntu's rrdtool.
- librrd8 is in main, but the Perl module (`librrds-perl`) is only in universe, outside Ubuntu's ordinary security
  tracking.
- It also pulls in the graphing dependencies, and the version is no longer ours.

## What zmlogger and zmrrdfetch call

| Call | Who | What is passed | 1.11.0 |
|---|---|---|---|
| `RRDs::create` | zmlogger | `--start now --step 30`, one `DS:<name>:<type>:<heartbeat>:U:U` per column, four `RRA:AVERAGE:0.9999:…` | same syntax. The types come from the `rrd_column_type` table: GAUGE, ABSOLUTE and COUNTER, and nothing else in `LoggerSchema.pm` (35, 13 and 6 columns). DS names are cut to 19 characters, the limit of both versions |
| `RRDs::update` | zmlogger | `N:v1:v2…`, `U` for a missing value | same |
| `RRDs::info` | zmrrdfetch | reads `rra[N].pdp_per_row` to learn the resolutions | the key still exists (`rrd_info.c`) |
| `RRDs::fetch` | zmrrdfetch | `--start`, `--end`, `--resolution`, `AVERAGE`, and returns `($start, $step, $names, $data)` | same |
| `RRDs::error` | both | | same |

Nothing needs changing in zmlogger or zmrrdfetch, which the tests will have to confirm.

In the recipe, `--with-perl-options` today passes `LIBS='-LOZCL -lm -lpng -lz -lfreetype'`. In 1.11.0, the
`Makefile.PL` built in the tree links `RRDs.so` to `-lrrd` itself. We keep `INSTALL_BASE` and `LIB`, and remove the
`LIBS` list.

## The format of existing RRDs

- **1.2.30** writes format `0003` (`RRD_VERSION` of `rrd_format.h`).
- **1.11.0** writes `0003` by default (`rrd_create.c`). It moves to `0004` only for MHWPREDICT or a smoothing
  window, and to `0005` only for DCOUNTER or DDERIVE. zmlogger uses none of these: its new files stay `0003`.
- **1.11.0 reads** every format up to `0005` (`rrd_open.c`). It refuses only a file made on another architecture
  (the "float cookie"), which is not our case: it is the same machine, on amd64.

Hence:
- **no conversion at upgrade**: the `<logger_data_directory>/rrds/*.rrd` files are read as they are;
- **rolling back remains possible**: 1.2.30 reads the `0003` files that 1.11.0 will have created;
- a `dump` followed by a `restore` would serve only to change architecture, and route 1 removes `restore`.

**To try before shipping**:
- a file created and filled by 1.2.30, read by 1.11.0 (`info`, `fetch`): same result;
- the reverse too.

## The cost in recipes

| Recipe | What changes |
|---|---|
| rrdtool | one patch, in `thirdparty/rrdtool/` and `versions.def`, on the Debian side only (see below) |
| libart, libpng, freetype | no consumer left. Removing them from `build-order` touches a shared file, and is a separate decision. As long as they stay there, they are built for nothing |
| the others | nothing. librrd has no consumer outside its recipe, and zimbra-core-components depends only on zimbra-rrdtool |

The rrdtool patch:
- `RRDTOOL_VERSION` at 1.11.0, and the source pinned;
- `pkgadd_deb` and `Build-Depends`: Ubuntu's glib, instead of zimbra-libart-dev, zimbra-libpng-dev and
  zimbra-freetype-dev;
- the configure options, and `--with-perl-options` without `LIBS`;
- the `.install` files without librrd_th, and the shlibs at `librrd 8`.

**The tests**:
- build in the chain image, on jammy and noble;
- `liens.py` must report no undeclared link;
- on a copy of a logger host's data: zmlogger creates and updates from an excerpt of `zimbra-stats.log`, then
  zmrrdfetch returns the same CSVs with 1.2.30 and with 1.11.0, on the same files.

## To decide

1. **Whether to upgrade.** No advisory is reachable: this is maintenance, and getting rid of libart.
2. **Without graphing** (route 1, recommended), or with cairo and pango (route 2).
3. **Removing libart, libpng and freetype** from `build-order`.
