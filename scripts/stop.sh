#!/bin/bash
while pkill -a -x "$1"; do sleep 0.2; done
