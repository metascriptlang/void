#ifndef VOID_PICTURE_OFF_FRAME_CHECK_H
#define VOID_PICTURE_OFF_FRAME_CHECK_H

#include <stdint.h>

// Makes two pictures of files beside the page: a UASTC one of `side` by `side` texels, its blocks those of
// `uastc` over and over, and the first half of `etc1s`.
void voidCheckMakePictures(const char *uastc, const char *etc1s, int32_t side);
// Their URLs, "" until they are made.
const char *voidCheckLargePicture(void);
const char *voidCheckCutPicture(void);

#endif
