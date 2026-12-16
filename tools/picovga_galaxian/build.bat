@echo off
ca65 -t none --cpu 65C02 galaxian.asm -o galaxian.o || exit /b 1
ld65 -t none -S $3100 galaxian.o -o galaxian.bin || exit /b 1
python ..\ihex_gen.py galaxian.bin 3100 galaxian.hex || exit /b 1
