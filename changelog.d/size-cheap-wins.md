- A client that sets no size limit (`withReadMaxBytes`,
  `withWriteMaxBytes`) no longer carries the limits' error texts: such
  a program is about 120 B smaller gzipped, and one that sets a limit
  is a few dozen bytes smaller too.
