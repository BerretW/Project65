# Další práce

Pokračovat podle TASKS.md, zejména převést Rust sběrnici a periferie používané
Studiem na nezávislé C++20 jádro, ověřit PicoVGA podle dostupných podkladů a doplnit
nezávislé testy CPU a periferií. Ověřit dialog ROM a GUI na Linuxu;
hardwarové časování a přesný PicoVGA font zůstávají neověřené.

Archiv `Firmware/release/BB_V7_Bootloader_src.zip` obsahuje `src/pckybd.asm`,
ale ten popisuje přímé PS/2 hodiny a data na VIA portu. Není tím doložen
protokol ATtiny26 mezi PS/2 konektorem a VIA na aktuální desce; tyto dvě
revize se nesmí zaměnit.
