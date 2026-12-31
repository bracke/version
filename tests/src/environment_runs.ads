with Hostkit.Process;

--  Programs run with variables of their own, as `env` runs them. The tests
--  start nothing through env itself: on Windows it is an MSYS program, which
--  expands braces and globs in the arguments it is handed (HEAD^{tree}
--  reaches git as HEAD^tree).
package Environment_Runs is

   --  Run Words: NAME=VALUE for each variable to set and -u NAME for each to
   --  leave out, then the program (a path, or a name found on PATH), then its
   --  arguments. The variables are
   --  this process's while the program runs, and put back after.
   --  @param Words The variables, the program and its arguments; a program
   --  named env is passed over, its own words read the same way.
   --  @param Working_Directory Where the program runs; "" for here.
   --  @param Stdin_Path The file it reads.
   --  @param Stdout_Path The file its output goes to.
   --  @param Stderr_Path The file its errors go to.
   --  @param Timeout_Ms How long it may take.
   --  @return What became of it; not started where no program is found.
   function Run
     (Words             : Hostkit.String_Vectors.Vector;
      Working_Directory : String := "";
      Stdin_Path        : String;
      Stdout_Path       : String;
      Stderr_Path       : String;
      Timeout_Ms        : Natural)
      return Hostkit.Process.Process_Outcome;

end Environment_Runs;
