10 REM Definice adres portu APARTS_BUS (base = $CE00)
20 BASE = $ce00
30 REG_BG   = BASE + 0
40 REG_AHI  = BASE + 1
50 REG_AMID = BASE + 2
60 REG_ALO  = BASE + 3
70 REG_DATA = BASE + 4
80 REG_MODE = BASE + 13
90 REG_STAT = BASE + 15

100 REM 1. Test pripravenosti a vymazani SRAM
110 IF (PEEK(REG_STAT) AND 1) = 0 THEN GOTO 110
120 POKE REG_STAT, 1 : REM Spusti mazani SRAM

130 REM 2. Nastaveni barvy pozadi (modra: R=0, G=0, B=3)
140 POKE REG_BG, 3

150 REM 3. Nastaveni kurzoru na zacatek SRAM (adresa 0)
160 POKE REG_AHI, 0
170 POKE REG_AMID, 0
180 POKE REG_ALO, 0

190 REM 4. Prepnuti do textoveho rezimu s blikajicim kurzorem (0x02)
200 POKE REG_MODE, 2

210 REM 5. Vypsani retezce "AHOJ SVETE!"
220 READ A$: IF A$ = "END" THEN GOTO 300
230 FOR I = 1 TO LEN(A$)
240   C = ASC(MID(A$, I, 1))
255   IF (PEEK(REG_STAT) AND 1) = 0 THEN GOTO 255 :REM cekani na pripravenost
260   POKE REG_DATA, C :REM Zapis znaku (adresa se sama posune +1)
270 NEXT I
280 DATA "APARTS_BUS 6502 CONTROLLER READY.", "AHOJ SVETE!", "END"