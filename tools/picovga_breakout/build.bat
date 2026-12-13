@echo off
ca65 -t none --cpu 65C02 breakout.asm -o breakout.o || exit /b 1
ld65 -t none -S $3100 breakout.o -o breakout.bin || exit /b 1
python ..\ihex_gen.py breakout.bin 3100 breakout.hex || exit /b 1
