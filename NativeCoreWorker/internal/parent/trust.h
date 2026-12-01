#ifndef XILIU_NATIVE_PARENT_TRUST_H
#define XILIU_NATIVE_PARENT_TRUST_H
char *xiliu_parent_proof(int fd, const char *worker, const char *team, int *error);
char *xiliu_broker_self(int *error);
char *xiliu_broker_resource(int fd, int *error);
void xiliu_parent_free(void *value);
#endif
