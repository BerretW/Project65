@echo off
ca65 -t none --cpu 65C02 tick_test.asm -o tick_test.o || exit /b 1
ld65 -t none -S $3100 tick_test.o -o tick_test.bin || exit /b 1
python ..\ihex_gen.py tick_test.bin 3100 tick_test.hex || exit /b 1
