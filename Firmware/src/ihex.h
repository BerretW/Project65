/* ihex.h – Intel HEX loader
 *
 * Vraci: 0   = OK
 *        $FF = preruseno ESC
 *        1..254 = pocet chybnych zaznamu nebo adres mimo RAM
 */
extern unsigned char ihex_load(void);
