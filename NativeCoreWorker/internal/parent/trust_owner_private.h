#ifndef TIDEWAY_PARENT_AUXILIARY_OWNER_PRIVATE_H
#define TIDEWAY_PARENT_AUXILIARY_OWNER_PRIVATE_H
// Process-local status only. No owner token or authority is decoded from wire,
// environment, a descriptor integer, or a previously serialized trust proof.
int tideway_parent_auxiliary_error(void);
#endif
