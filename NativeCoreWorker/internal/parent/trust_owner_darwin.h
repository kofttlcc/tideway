// Private responsibility for FDs opened by the trust helpers. The node is
// reserved before acquisition, registered before observation, and remains in
// the process-local ledger if the first close has any ambiguous outcome.
// No caller can reconstruct responsibility using a descriptor integer.
#include <pthread.h>
#include <stdint.h>
#include <unistd.h>
#include "trust_owner_private.h"

typedef struct trustAuxiliaryOwner {
 uint64_t token;
 int fd;
 BOOL attempted;
 int closeError;
 BOOL identityKnown;
 struct stat original;
 struct trustAuxiliaryOwner *next;
} trustAuxiliaryOwner;

static pthread_mutex_t trustAuxiliaryLock=PTHREAD_MUTEX_INITIALIZER;
static trustAuxiliaryOwner *trustAuxiliaryLedger=NULL;
static uint64_t trustAuxiliaryToken=0;
static int trustAuxiliaryFirstCloseError=0;


int tideway_parent_auxiliary_error(void) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 int error=trustAuxiliaryFirstCloseError;
 pthread_mutex_unlock(&trustAuxiliaryLock);
 return error;
}

static BOOL trustAuxiliaryUsableLocked(trustAuxiliaryOwner *owner) {
 if(!owner || owner->attempted || trustAuxiliaryFirstCloseError) {
  errno=owner && owner->closeError?owner->closeError:
   trustAuxiliaryFirstCloseError?trustAuxiliaryFirstCloseError:EBADF;
  return NO;
 }
 return YES;
}

static trustAuxiliaryOwner *trustAuxiliaryOpen(trustAuxiliaryOwner *directory,
 const char *path,int flags) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 if(trustAuxiliaryFirstCloseError || (directory && !trustAuxiliaryUsableLocked(directory))) {
  errno=trustAuxiliaryFirstCloseError?:EBADF;
  pthread_mutex_unlock(&trustAuxiliaryLock);return NULL;
 }
 // Reserve before the syscall: an allocation failure cannot orphan a newly
 // acquired FD. The lock also prevents authority following another close error.
 trustAuxiliaryOwner *owner=calloc(1,sizeof(*owner));
 if(!owner){errno=ENOMEM;pthread_mutex_unlock(&trustAuxiliaryLock);return NULL;}
 int fd=directory?openat(directory->fd,path,flags):open(path,flags);
 if(fd<0){int error=errno;free(owner);pthread_mutex_unlock(&trustAuxiliaryLock);errno=error;return NULL;}
 owner->fd=fd;owner->token=++trustAuxiliaryToken;
 owner->next=trustAuxiliaryLedger;trustAuxiliaryLedger=owner;
 pthread_mutex_unlock(&trustAuxiliaryLock);return owner;
}

static int trustAuxiliaryStat(trustAuxiliaryOwner *owner,struct stat *value) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 if(!trustAuxiliaryUsableLocked(owner)){pthread_mutex_unlock(&trustAuxiliaryLock);return -1;}
 int result=fstat(owner->fd,value);
 int error=errno;
 if(result==0 && !owner->identityKnown){owner->original=*value;owner->identityKnown=YES;}
 pthread_mutex_unlock(&trustAuxiliaryLock);errno=error;return result;
}

static int trustAuxiliaryExtendedStat(trustAuxiliaryOwner *owner,struct stat *value,filesec_t security) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 if(!trustAuxiliaryUsableLocked(owner)){pthread_mutex_unlock(&trustAuxiliaryLock);return -1;}
 int result=fstatx_np(owner->fd,value,security),error=errno;
 pthread_mutex_unlock(&trustAuxiliaryLock);errno=error;return result;
}

static ssize_t trustAuxiliaryRead(trustAuxiliaryOwner *owner,void *buffer,size_t length) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 if(!trustAuxiliaryUsableLocked(owner)){pthread_mutex_unlock(&trustAuxiliaryLock);return -1;}
 ssize_t result=read(owner->fd,buffer,length);
 int error=errno;pthread_mutex_unlock(&trustAuxiliaryLock);errno=error;return result;
}

static int trustAuxiliaryClose(trustAuxiliaryOwner *owner) {
 if(!owner)return 0;
 pthread_mutex_lock(&trustAuxiliaryLock);
 if(owner->attempted){int error=owner->closeError;pthread_mutex_unlock(&trustAuxiliaryLock);return error;}
 // Stop every use of this integer before making the first syscall. A later
 // EBADF cannot resolve an ambiguous first result, even if the number is reused.
 owner->attempted=YES;
 int result=close(owner->fd);
 owner->closeError=result==0?0:(errno?:EIO);
 if(owner->closeError) {
  if(!trustAuxiliaryFirstCloseError)trustAuxiliaryFirstCloseError=owner->closeError;
 } else {
  trustAuxiliaryOwner **entry=&trustAuxiliaryLedger;
  while(*entry && *entry!=owner)entry=&(*entry)->next;
  if(*entry)*entry=owner->next;
 }
 int error=owner->closeError;pthread_mutex_unlock(&trustAuxiliaryLock);return error;
}

static int trustAuxiliaryFinish(trustAuxiliaryOwner *owner) {
 int error=trustAuxiliaryClose(owner);
 // A successful close may retire its token. An ambiguous result retains the
 // node and original observation until process exit, without retrying its FD.
 if(owner && !error)free(owner);
 return error;
}

static int trustAuxiliaryCleanup(void) {
 pthread_mutex_lock(&trustAuxiliaryLock);
 // All normal scopes finish themselves. The retained nodes have already had
 // their first close; cleanup is observation only, never an integer-based retry.
 int error=trustAuxiliaryFirstCloseError;
 pthread_mutex_unlock(&trustAuxiliaryLock);return error;
}
