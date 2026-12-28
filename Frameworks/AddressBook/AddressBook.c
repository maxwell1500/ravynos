/*
 * AddressBook -- ravynOS AddressBook C surface.
 *
 * ravynOS has no system Contacts/AddressBook database; entry points report
 * no shared address book cleanly without logging.
 */
#include <stddef.h>

#define AB_EXPORT __attribute__((visibility("default")))

void *AB_EXPORT
ABGetSharedAddressBook(void)
{
	return NULL;
}

void *AB_EXPORT
ABAddressBookCreate(void)
{
	return NULL;
}
