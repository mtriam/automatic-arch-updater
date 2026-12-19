# tests/when.sh - sourced by tests/run.sh: "when to build" (memory and CPU gates of the AUR auto-build), validators

rc_is "valid_gb: 0 (off)" 0 valid_gb 0
rc_is "valid_gb: 128" 0 valid_gb 128
rc_is "valid_gb: 129" 1 valid_gb 129
rc_is "valid_gb: junk" 1 valid_gb x
rc_is "valid_gb: leading zero" 1 valid_gb 03
rc_is "valid_pct: 0 (off)" 0 valid_pct 0
rc_is "valid_pct: 99" 0 valid_pct 99
rc_is "valid_pct: 100" 0 valid_pct 100
rc_is "valid_pct: 101" 1 valid_pct 101
rc_is "valid_pct: leading zero" 1 valid_pct 05
rc_is "valid_win: 1" 0 valid_win 1
rc_is "valid_win: 60" 0 valid_win 60
rc_is "valid_win: 0" 1 valid_win 0
rc_is "valid_win: 61" 1 valid_win 61
rc_is "valid_retry: 1" 0 valid_retry 1
rc_is "valid_retry: 999" 0 valid_retry 999
rc_is "valid_retry: 0" 1 valid_retry 0
rc_is "valid_retry: 1000" 1 valid_retry 1000

# ---- memory
printf 'MemTotal:       16384000 kB\nMemFree:          100000 kB\nMemAvailable:    2097152 kB\n' > "$TMPD/when-meminfo"
AAU_PROC_MEMINFO="$TMPD/when-meminfo"; unset AAU_AB_MIN_MEM_MB
AAU_AB_MEM_GB=3; AB_WHY=""
rc_is "ab_mem_low: 2048 MB available, 3 GB needed" 0 ab_mem_low
case "$AB_WHY" in *"only 2048 MB"*"3072 MB needed"*) ok ;; *) bad "ab_mem_low: reason" "2048 MB / 3072 MB" "$AB_WHY" ;; esac
AAU_AB_MEM_GB=2
rc_is "ab_mem_low: exactly enough" 1 ab_mem_low
AAU_AB_MEM_GB=0
rc_is "ab_mem_low: 0 = no check" 1 ab_mem_low
AAU_AB_MEM_GB=3; AAU_AB_MIN_MEM_MB=1000
rc_is "ab_mem_low: the environment value wins (lower)" 1 ab_mem_low
AAU_AB_MIN_MEM_MB=4096
rc_is "ab_mem_low: the environment value wins (higher)" 0 ab_mem_low
unset AAU_AB_MIN_MEM_MB
AAU_AB_MEM_GB=junk
rc_is "ab_mem_low: an invalid value falls back to 3 GB" 0 ab_mem_low
AAU_AB_MEM_GB=3; AAU_PROC_MEMINFO="$TMPD/when-no-such-file"
rc_is "ab_mem_low: unreadable meminfo gives no verdict" 1 ab_mem_low

# ---- CPU (two samples of a fake /proc/stat; the stubbed sleep swaps in the second one)
printf '%s\n' 'cpu  100 0 100 800 0 0 0 0 0 0' 'cpu0 50 0 50 400 0 0 0 0 0 0' 'cpu1 50 0 50 400 0 0 0 0 0 0' 'intr 1 2 3' > "$TMPD/when-stat1"
printf '%s\n' 'cpu  150 0 150 900 0 0 0 0 0 0' 'cpu0 95 0 95 410 0 0 0 0 0 0' 'cpu1 55 0 55 490 0 0 0 0 0 0' 'intr 4 5 6' > "$TMPD/when-stat2"
sleep() { cp -- "$TMPD/when-stat2" "$TMPD/when-stat"; }
cpu_run() { cp -- "$TMPD/when-stat1" "$TMPD/when-stat"; AB_WHY=""; ab_cpu_busy; }
AAU_PROC_STAT="$TMPD/when-stat"; AAU_AB_CPU_WIN=1
# core 0 is 90% busy, core 1 10%, the whole CPU 50%
AAU_AB_CPU_CORE=80; AAU_AB_CPU_TOTAL=0
rc_is "ab_cpu_busy: one core at 90% is over the core limit" 0 cpu_run
case "$AB_WHY" in *"core 0"*"90%"*) ok ;; *) bad "ab_cpu_busy: core reason" "core 0 ... 90%" "$AB_WHY" ;; esac
AAU_AB_CPU_CORE=90
rc_is "ab_cpu_busy: exactly at the limit counts as busy" 0 cpu_run
AAU_AB_CPU_CORE=95; AAU_AB_CPU_TOTAL=40
rc_is "ab_cpu_busy: the whole CPU at 50% is over its limit" 0 cpu_run
case "$AB_WHY" in *"CPU is 50%"*) ok ;; *) bad "ab_cpu_busy: total reason" "CPU is 50%" "$AB_WHY" ;; esac
AAU_AB_CPU_CORE=95; AAU_AB_CPU_TOTAL=60
rc_is "ab_cpu_busy: under both limits" 1 cpu_run
AAU_AB_CPU_CORE=0; AAU_AB_CPU_TOTAL=0
rc_is "ab_cpu_busy: both limits 0 = no check" 1 cpu_run

# ---- both gates together
AAU_AB_MEM_GB=0; AAU_AB_CPUWAIT=0; AAU_AB_CPU_CORE=80; AAU_AB_CPU_TOTAL=40
gate_run() { cp -- "$TMPD/when-stat1" "$TMPD/when-stat"; ab_gate_wait; }
rc_is "ab_gate_wait: CPU check off = go" 1 gate_run
AAU_AB_CPUWAIT=1
rc_is "ab_gate_wait: busy CPU = wait" 0 gate_run
AAU_AB_CPU_CORE=95; AAU_AB_CPU_TOTAL=60
rc_is "ab_gate_wait: quiet CPU = go" 1 gate_run
AAU_PROC_MEMINFO="$TMPD/when-meminfo"; AAU_AB_MEM_GB=3; AAU_AB_CPUWAIT=0
rc_is "ab_gate_wait: low memory = wait" 0 gate_run

# ---- power: battery level and AC power (update gate and build gate share power_wait)
mkdir -p "$TMPD/when-pw/BAT0"; AAU_POWER_DIR="$TMPD/when-pw"
pw() { printf '%s\n' "$1" > "$TMPD/when-pw/BAT0/status"; printf '%s\n' "$2" > "$TMPD/when-pw/BAT0/capacity"; }
pw Discharging 25
rc_is "power_wait: below the limit waits" 0 power_wait 30 0
eq "power_wait: reason names level and limit" "low battery (25%, limit 30%)" "$POWER_WHY"
rc_is "power_wait: exactly at the limit goes" 1 power_wait 25 0
rc_is "power_wait: limit 0 = no limit" 1 power_wait 0 0
rc_is "power_wait: an invalid limit = no limit" 1 power_wait x 0
rc_is "power_wait: AC required, on battery" 0 power_wait 0 1
eq "power_wait: AC reason" "on battery (AC power required)" "$POWER_WHY"
pw Charging 5
rc_is "power_wait: charging never waits" 1 power_wait 30 1
AAU_POWER_DIR="$TMPD/when-no-battery"
rc_is "power_wait: no battery never waits" 1 power_wait 30 1
AAU_POWER_DIR="$TMPD/when-pw"; AAU_AB_MEM_GB=0; AAU_AB_CPUWAIT=0
pw Discharging 80; AAU_AB_AC=1; AAU_AB_MINBAT=0
rc_is "ab_gate_wait: AC required, on battery = wait" 0 gate_run
eq "ab_gate_wait: reason" "on battery (AC power required)" "$AB_WHY"
unset AAU_AB_AC AAU_AB_MINBAT
rc_is "ab_gate_wait: 80% on battery, default limit 40 = go" 1 gate_run
pw Discharging 30
rc_is "ab_gate_wait: 30% on battery, default limit 40 = wait" 0 gate_run
pw Charging 30
rc_is "ab_gate_wait: charging = go" 1 gate_run
unset AAU_AB_AC AAU_AB_MINBAT; AAU_POWER_DIR="$TMPD/pw"

unset -f sleep cpu_run gate_run
unset AAU_PROC_MEMINFO AAU_PROC_STAT AAU_AB_MEM_GB AAU_AB_CPUWAIT AAU_AB_CPU_CORE AAU_AB_CPU_TOTAL AAU_AB_CPU_WIN
