with AUnit.Test_Filters;
with AUnit.Options;
with Ada.Command_Line;
with Version.Platform;
with AUnit;
with Ada.Environment_Variables;
with AUnit.Reporter.Text;
with AUnit.Run;
with All_Suites;

--  AUnit's plain Test_Runner reports success however many assertions
--  failed, so a build server ticks a job green over a failing suite.
--  The outcome is carried in the exit status here instead.
procedure Tests is
   use type AUnit.Status;

   function Runner is new AUnit.Run.Test_Runner_With_Status (All_Suites.Suite);
   Reporter : AUnit.Reporter.Text.Text_Reporter;
   Status   : AUnit.Status;
   Filter   : aliased AUnit.Test_Filters.Name_Filter;
   Options  : AUnit.Options.AUnit_Options := AUnit.Options.Default_Options;
begin
   --  Byte-exact output, the way bin/main sets it up: the suite prints
   --  captured transcripts, and a host terminator in the report would
   --  differ from the LF the tools wrote.
   Version.Platform.Use_Byte_Exact_Standard_Streams;
   --  Run hermetically: the CLI reads git's full system/global config stack,
   --  and the CLI-integration tests spawn bin/main (and real git) as
   --  subprocesses that inherit this environment, so pin the config scope to
   --  keep behaviour reproducible regardless of the developer's ~/.gitconfig.
   --  Real git in fixtures still needs init.defaultBranch=main, injected via
   --  GIT_CONFIG_COUNT (git honours it; Version.Config does not read that
   --  channel, so version's own config view stays clean).
   Ada.Environment_Variables.Set ("GIT_CONFIG_NOSYSTEM", "1");
   Ada.Environment_Variables.Set ("GIT_CONFIG_GLOBAL", "/dev/null");
   Ada.Environment_Variables.Clear ("GIT_CONFIG_SYSTEM");
   Ada.Environment_Variables.Set ("GIT_CONFIG_COUNT", "1");
   Ada.Environment_Variables.Set ("GIT_CONFIG_KEY_0", "init.defaultBranch");
   Ada.Environment_Variables.Set ("GIT_CONFIG_VALUE_0", "main");
   --  Git for Windows runs its shell on the MSYS runtime, which rewrites
   --  arguments that look like POSIX paths ("/TWO/,+2", "/dev/null") into
   --  Windows paths before handing them to a native program -- so `blame
   --  -L /re/,+2` reached both tools mangled and both answered with usage.
   --  Turn the rewriting off; on other hosts these are inert variables.
   Ada.Environment_Variables.Set ("MSYS_NO_PATHCONV", "1");
   Ada.Environment_Variables.Set ("MSYS2_ARG_CONV_EXCL", "*");

   if Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (1) = "--only" then
      AUnit.Test_Filters.Set_Name (Filter, Ada.Command_Line.Argument (2));
      Options.Filter := Filter'Unchecked_Access;
   elsif Ada.Command_Line.Argument_Count /= 0 then
      raise Constraint_Error with "usage: tests [--only NAME_PREFIX]";
   end if;
   Status := Runner (Reporter, Options);

   if Status /= AUnit.Success then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Tests;