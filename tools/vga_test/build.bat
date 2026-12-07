@echo off
ca65 -t none --cpu 65C02 vga_test.asm -o vga_test.o || exit /b 1

ld65 -t none -S $3100 vga_test.o -o vga_test.bin || exit /b 1
python ../ihex_gen.py vga_test.bin 3100 vga_test.hex || exit /b 1