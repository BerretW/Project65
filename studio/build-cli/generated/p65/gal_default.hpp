#pragma once

namespace p65::detail {
inline constexpr char defaultGalPld[] = R"P65GAL(Name     Project65 ;
Partno   GAL22V10-01 ;
Date     2026-12-10 ;
Rev      1.0 ;
Designer User ;
Company  Local Lab ;
Device   g22v10 ;

/* INPUTS */

PIN 1  = PHI2;
PIN 2  = A8;
PIN 3  = A9;
PIN 4  = A10;
PIN 5  = A11;
PIN 6  = A12;
PIN 7  = A13;
PIN 8  = A14;
PIN 9  = A15;
PIN 10 = RW;
PIN 11 = WRITE_LOCK;
PIN 13 = RESET_N;

/* ACTIVE LOW OUTPUTS */

PIN 23 = !RAM_CS;
PIN 22 = !MMU_A;
PIN 21 = !MMU_B;
PIN 20 = !ROM_CS;
PIN 19 = !IO_CS;
PIN 18 = !MEMR;
PIN 17 = !MEMW;
PIN 16 = !EEPROM_WE;

/* ADDRESS DECODER */

RAM_CS = !A15;

MMU_A = A15 & !A14 & !A13;
MMU_B = A15 & !A14 & A13;

IO_CS = A15 & A14 &
        !A13 & !A12 & !A11 &
        !A10 & !A9 & !A8;

ROM_CS = A15 & A14 &
         (A13 # A12 # A11 #
          A10 # A9 # A8);

/* BUS CONTROL */

MEMR = PHI2 & RW;
MEMW = PHI2 & !RW;

/* EEPROM WRITE PROTECTION */

EEPROM_WE = PHI2 & !RW &
            !WRITE_LOCK & RESET_N;
)P65GAL";
}
