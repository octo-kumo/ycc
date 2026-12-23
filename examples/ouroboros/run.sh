#!/bin/bash

YCC=../../ycc

$YCC relay.y -o stage_y && ./stage_y > stage_c1.c
gcc stage_c1.c -o stage_c1 && ./stage_c1 > stage_rs.rs
rustc stage_rs.rs -o stage_rs && ./stage_rs > stage_c2.c
gcc stage_c2.c -o stage_c2 && ./stage_c2 > stage_y2.y
diff -u relay.y stage_y2.y
$YCC stage_y2.y -o stage_y2 && ./stage_y2 | diff -u stage_c1.c -