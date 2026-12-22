// SPDX-License-Identifier: GPL-2.0-or-later
import "native"

Motor {
    // Tempo gestu: droga palców do pełnego rozłożenia i czas reakcji sprężyny po puszczeniu.
    travel: 260
    response: 0.36
    // Po 30 s bez gestu oddaj pamięć graficzną. Mniej = oszczędniej, więcej = rzadziej pierwszy
    // gest po przerwie wolniejszy o kilka ms.
    trimDelay: 30000
}
