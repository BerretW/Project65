@echo off
ca65 -t none --cpu 65C02 vga_test.asm -o vga_test.o || exit /b 1
ld65 -t none -S $3100 vga_test.o -o vga_test.bin || exit /b 1
python ../ihex_gen.py vga_test.bin 3100 vga_test.hex || exit /b 1

ca65 -t none --cpu 65C02 petscii_test.asm -o petscii_test.o || exit /b 1
ld65 -t none -S $3100 petscii_test.o -o petscii_test.bin || exit /b 1
python ../ihex_gen.py petscii_test.bin 3100 petscii_test.hex || exit /b 1

ca65 -t none --cpu 65C02 pico_stress.asm -o pico_stress.o || exit /b 1
ld65 -t none -S $3100 pico_stress.o -o pico_stress.bin || exit /b 1
python ../ihex_gen.py pico_stress.bin 3100 pico_stress.hex || exit /b 1