# Linux x86-64. Build with -g; run gdb -nx -q -batch -x allocations.gdb PROGRAM.
# y_alloc_pf calls y_alloc. Count entry once, not slow-path retries or bytes.
set pagination off
set confirm off
set $active = 0
set $events = 0
set $case = 0
set $control = 0
set $bad = 0
break *begin_count
commands
  silent
  set $active = 1
  set $events = 0
  set $case = $case + 1
  continue
end
break *y_alloc
commands
  silent
  set $events = $events + $active
  continue
end
break *end_count
commands
  silent
  set $active = 0
  if $case == 1 || $case == 6 || $case == 9 || $case == 11
    set $control = $events
    if ($case == 1 && $control != 0) || ($case != 1 && $control == 0)
      set $bad = 1
    end
  end
  printf "case %2d: %d allocations (control %d)\n", $case, $events, $control
  if $events != $control
    set $bad = 1
  end
  continue
end
run
if $bad || $case != 12 || $active || $_exitcode != 0
  quit 1
end
