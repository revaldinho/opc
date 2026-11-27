/*
  This is a BCPL translation of a program to
  Draw a Mandelbrot Set using ASCII characters. Resolution = 79x49.
  that was implemented in T3X by Nils M.Holm<fs29@rumms.uni-mannheim.de>

  Translation by Martin Richards,  early July 1998

  Some minor optimisation to run quicker as part of the OPC7 regression tests. REv.
*/

GET "libhdr"

MANIFEST
{ SCALE = 128
  SCALEX2= 2*SCALE

//FULL = 219; UPPER =  223; LOWER = 220; EMPTY = '*s'  // IBM PC
  FULL = 'M'; UPPER = '*"'; LOWER = 'm'; EMPTY = '*s'  // ASCII
}

LET f(x, y) = VALOF
{ LET zr = 0
  LET zi = 0
  LET cr = x*SCALE/25
  LET ci = y*SCALE/20

  FOR i = 0 TO 100 DO
  {
    LET ir = (zr*zr - zi*zi)/SCALE;  
    zi := (zr*zi + zi*zr)/SCALE + ci;
    zr := ir + cr;
    IF zi > SCALEX2  | zr > SCALEX2 |
       zi < -SCALEX2 | zr < -SCALEX2 RESULTIS 1
  }
  RESULTIS 0
}

LET start() = VALOF
{ LET line = VEC 64
  LET even = 0;

  FOR y=-15 TO 16 DO
  { FOR x=-47 TO 16 DO
    { LET r = f(x,y);
      TEST even THEN line!(x+47) := line!(x+47)-> r-> FULL,  UPPER,
                                                  r-> LOWER, EMPTY
                ELSE line!(x+47) := r
    }
    FOR i = 0 TO 62 DO TEST (line!i)>31 THEN wrch(line!i) ELSE wrch(' ')
    newline()
    even := ~even
  }
  RESULTIS 0
}

