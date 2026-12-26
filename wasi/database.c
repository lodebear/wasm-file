/* The compiled database of magic numbers, as a part of the component. To read it
 * from a file at each start takes more than a second in the sandbox. */
#include "compat.h"

_Alignas(16) const unsigned char compat_database[] = {
#embed "magic.mgc"
};
const size_t compat_database_size = sizeof(compat_database);
