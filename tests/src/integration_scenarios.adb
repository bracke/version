with Hostkit.Fs;
with GNAT.Regpat;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Hostkit.Process;
with Project_Tools.Files;
with Project_Tools.Processes;
with Version.Test_Support;
with Environment_Runs;
with Fixture_Programs;

package body Integration_Scenarios is
   package D renames Ada.Directories;
   package F renames Project_Tools.Files;
   package P renames Project_Tools.Processes;
   package S renames Ada.Strings.Fixed;
   LF : constant Character := ASCII.LF;
   HT : constant Character := ASCII.HT;
   NUL : constant Character := ASCII.NUL;
   Sides : constant String := "gv";
   CLI : constant String := Version.Test_Support.CLI_Command (D.Current_Directory);
   function U (Value : String) return Unbounded_String renames To_Unbounded_String;
   function Str (Value : Unbounded_String) return String renames To_String;
   function Img (N : Integer) return String is (S.Trim (N'Image, Ada.Strings.Both));
   function Trim (Data : String) return String is
      Last : Natural := Data'Last;
   begin
      while Last >= Data'First and then Data (Last) = LF loop
         Last := Last - 1;
      end loop;
      return Data (Data'First .. Last);
   end Trim;

   function Quote (Value : String) return String is
      Result : Unbounded_String := U ("'");
   begin
      for C of Value loop
         if C = ''' then
            Append (Result, "'\''");
         else
            Append (Result, C);
         end if;
      end loop;
      return Str (Result) & "'";
   end Quote;

   function Has (Data, Part : String) return Boolean is (S.Index (Data, Part) /= 0);
   type Response is record
      Code : Integer;
      Stdout, Stderr : Unbounded_String;
   end record;

   procedure Run (Root : String; Test : Scenario) is
      Scratch : constant String := Version.Test_Support.Fresh_Temp_Dir ("comparison");
      Dir : Unbounded_String := U (Root);
      Tool : Unbounded_String := U (CLI);
      Env : Unbounded_String;
      Date : Unbounded_String := U ("1700000000 +0000");
      function Path (Name : String) return String is (Str (Dir) & "/" & Name);
      function Read (Name : String) return String is (F.Read_Raw_File (Path (Name)));
      function Exists (Name : String) return Boolean is (D.Exists (Path (Name)));
      procedure Put (Name, Data : String; More : Boolean := False) is
      begin
         F.Write_Raw_File (Path (Name), (if More and then Exists (Name) then Read (Name) else "") & Data);
      end Put;

      procedure Select_Dir (Name : String := ""; Reset : Boolean := False) is
      begin
         Dir := U (if Name = "" then Root else Root & "/" & Name);
         if Reset then
            if Name = "" or else Has (Name, "..") or else Has (Name, "/") then
               raise Program_Error with "expected a fixture subdirectory";
            end if;
            if D.Exists (Str (Dir)) then
               Version.Test_Support.Cleanup (Str (Dir));
            end if;
            D.Create_Directory (Str (Dir));
         end if;
      end Select_Dir;

      function Exec (Cmd : String; Input : String := ""; Merge : Boolean := False) return Response is
         Args : Hostkit.String_Vectors.Vector :=
           [U ("LC_ALL=C"), U ("GIT_CONFIG_NOSYSTEM=1")];
         Result : Hostkit.Process.Process_Outcome;
      begin
         if Length (Date) > 0 then
            Args.Append (U ("GIT_AUTHOR_DATE=" & Str (Date)));
            Args.Append (U ("GIT_COMMITTER_DATE=" & Str (Date)));
         end if;
         for Arg of P.Split_Arguments (Str (Env) & " " & Cmd) loop
            Args.Append (Arg);
         end loop;
         F.Write_Raw_File (Scratch & "/in", Input);
         Result := Environment_Runs.Run
           (Args, Working_Directory => Str (Dir), Stdin_Path => Scratch & "/in",
            Stdout_Path => Scratch & "/out", Stderr_Path => Scratch & (if Merge then "/out" else "/err"),
            Timeout_Ms => 30_000);
         if not Result.Started or else Result.Timed_Out or else Result.Exit_Status in 126 | 127 then
            raise Program_Error with "cannot execute " & Cmd;
         end if;
         return (Result.Exit_Status, U (F.Read_Raw_File (Scratch & "/out")),
                 (if Merge then Null_Unbounded_String else U (F.Read_Raw_File (Scratch & "/err"))));
      end Exec;

      function Output (Cmd : String; Input : String := ""; Code : Integer := 0;
                       Merge : Boolean := False; Errors : Boolean := False) return String is
         R : constant Response := Exec (Cmd, Input, Merge);
      begin
         Assert (Code = -1 or else R.Code = Code, Cmd & " status" & R.Code'Image & LF & Str (R.Stderr));
         return Str (if Errors then R.Stderr else R.Stdout);
      end Output;

      procedure Do_Run (Cmd : String; Code : Integer := 0; Input : String := "") is
         Ignored : constant String := Output (Cmd, Input, Code);
         pragma Unreferenced (Ignored);
      begin
         null;
      end Do_Run;

      procedure Git (Args : String; Code : Integer := 0; Input : String := "") is
      begin
         Do_Run ("git " & Args, Code, Input);
      end Git;

      procedure Invoke (Args : String; Code : Integer := 0; Input : String := "") is
      begin
         Do_Run (Str (Tool) & " " & Args, Code, Input);
      end Invoke;

      function G (Args : String; Input : String := ""; Code : Integer := 0) return String is
        (Trim (Output ("git " & Args, Input, Code)));
      function V (Args : String; Input : String := ""; Code : Integer := 0) return String is
        (Trim (Output (Str (Tool) & " " & Args, Input, Code)));
      function Id (Ref : String := "HEAD") return String is (G ("rev-parse " & Ref));

      procedure Both (Args : String; Input : String := ""; Merge : Boolean := False;
                      Status_Only : Boolean := False; Code : Integer := -1) is
         A : constant Response := Exec ("git " & Args, Input, Merge);
         B : constant Response := Exec (Str (Tool) & " " & Args, Input, Merge);
      begin
         Assert (A.Code = B.Code and then (Code = -1 or else A.Code = Code),
                 Args & " exit codes" & A.Code'Image & B.Code'Image);
         Assert (Status_Only or else A.Stdout = B.Stdout, Args & LF & Str (A.Stdout) & LF & Str (B.Stdout));
      end Both;

      procedure Init (Name : String := "r") is
      begin
         Select_Dir (Name, Reset => True);
         Git ("init -q -b main");
         Git ("config user.email t@e");
         Git ("config user.name T");
      end Init;

      procedure Save (Subject : String; Files : String := "-A") is
      begin
         Git ("add " & Files);
         Git ("commit -qm " & Quote (Subject));
      end Save;

      procedure Seed (Data : String := "a" & LF; Name : String := "f"; Subject : String := "c") is
      begin
         Put (Name, Data);
         Save (Subject, Quote (Name));
      end Seed;

      procedure Choose (Side : Character) is
      begin
         Tool := U (if Side = 'g' then "git" else CLI);
         Init ([Side]);
      end Choose;

      function Lines (Data : String) return P.Argument_Vectors.Vector is
         Items : P.Argument_Vectors.Vector;
         Start : Positive := Data'First;
      begin
         for I in Data'Range loop
            if Data (I) = LF then
               Items.Append (U (Data (Start .. I - 1)));
               Start := I + 1;
            end if;
         end loop;
         if Start <= Data'Last then
            Items.Append (U (Data (Start .. Data'Last)));
         end if;
         return Items;
      end Lines;

      function Patch (Data : String) return String is
         Result : Unbounded_String;
      begin
         for L of Lines (Data) loop
            if GNAT.Regpat.Match ("^[0-9][0-9.]*(windows\.[0-9][0-9.]*)?$", Str (L)) then
               Append (Result, "VERSION");
            else
               Append (Result, L);
            end if;
            Append (Result, LF);
         end loop;
         if Data'Length /= 0 and then Data (Data'Last) /= LF then
            Delete (Result, Length (Result), Length (Result));
         end if;
         return Str (Result);
      end Patch;

      procedure Compare_Patch (Range_Arg : String) is
         Args : constant String := " format-patch --stdout " & Range_Arg;
      begin
         Assert (Patch (Output ("git" & Args)) = Patch (Output (CLI & Args)), Args);
      end Compare_Patch;

      procedure Cases is
      begin
         case Test is
         when Config_Values =>
            declare
               procedure Check (Value : String) is
                  Before : Unbounded_String;
               begin
                  for Side of Sides loop
                     Choose (Side);
                     Invoke ((if Side = 'g' then "config t.k " else "config set t.k ") & Quote (Value));
                     declare
                        Line : constant String := Output ("grep -a 'k =' .git/config");
                     begin
                        if Side = 'g' then
                           Before := U (Line);
                        else
                           Assert (Line = Str (Before), "config quoting " & Value);
                        end if;
                        Assert (G ("config t.k") = Value, "config readback");
                     end;
                  end loop;
               end Check;
            begin
               Check ("  hp # x  ");
               Check ("tr ");
               Check (" ld");
               Check ("q""q");
               Check ("b\s");
               Check ("s;c");
               Check ("plain");
            end;
         when Config_Unset =>
            Init ("v");
            Git ("config --add m.k one");
            Git ("config --add m.k two");
            Invoke ("config unset m.k", 5);
            Assert (G ("config --get-all m.k") = "one" & LF & "two", "preserve multiple values");
            Git ("config single.k solo");
            Invoke ("config unset single.k");
            Assert (G ("config --get-all single.k", Code => 1) = "", "removed single value");
         when Commit_Paragraphs =>
            Init;
            Put ("f", "x" & LF);
            Git ("add f");
            Both ("commit-tree " & G ("write-tree") & " -m one -m two", Code => 0);
         when Tree_Validation =>
            Init;
            declare
               B : constant String := G ("hash-object -w --stdin", "hello" & LF);
               procedure Bad (Value : String; Status : Integer) is
               begin
                  Assert (Output ("git mktree", Value, Status, Errors => True)
                          = Output (CLI & " mktree", Value, Status, Errors => True), "mktree error");
               end Bad;
            begin
               Bad ("garbage line" & LF, 128);
               Bad ("100644 tree " & B & HT & "f" & LF, -1);
               Both ("mktree", "100644 blob " & B & HT & "f" & LF, Code => 0);
            end;
         when Export_Refs =>
            Init;
            Seed (Subject => "c1");
            Git ("tag light");
            Git ("tag -a annot -m msg");
            Both ("fast-export --all", Code => 0);
            Both ("fast-export main", Code => 0);
         when Import_Without_From =>
            declare
               Tip : Unbounded_String;
               function Change (N, Value : String) return String is
                 ("blob" & LF & "mark :" & N & LF & "data 2" & LF & Value & LF & LF
                  & "commit refs/heads/m" & LF & "mark :" & (if N = "1" then "2" else "4") & LF
                  & "committer T <t@e> 1700000000 +0000" & LF & "data 3" & LF
                  & (if N = "1" then "c1" else "c2") & LF & "M 644 :" & N & " " & Value & LF & LF);
            begin
               for Side of Sides loop
                  Choose (Side);
                  Invoke ((if Side = 'g' then "fast-import --quiet" else "fast-import"),
                          Input => Change ("1", "a") & Change ("3", "b"));
                  if Side = 'g' then
                     Tip := U (Id ("refs/heads/m"));
                  else
                     Assert (Id ("refs/heads/m") = Str (Tip), "fast-import parent");
                     Assert (G ("ls-tree --name-only refs/heads/m") = "a" & LF & "b", "inherited files");
                  end if;
               end loop;
            end;
         when Pack_Keep =>
            Init;
            declare
               Pack : constant String := Output ("git pack-objects --stdout",
                                                 G ("hash-object -w --stdin", "data" & LF) & LF);
               function Keep return String is
                 (Trim (F.Read_Raw_File (Path (Trim (Output ("find .git/objects/pack -name '*.keep'"))))));
            begin
               Invoke ("index-pack --stdin --keep", Input => Pack);
               Assert (Keep = "", "empty keep file");
               Version.Test_Support.Cleanup (Path (".git/objects/pack"));
               D.Create_Directory (Path (".git/objects/pack"));
               Invoke ("index-pack --stdin --keep=why", Input => Pack);
               Assert (Keep = "why", "keep reason");
            end;
         when Binary_Merge =>
            Select_Dir ("r", Reset => True);
            Put ("cur", "x" & NUL & "z" & LF);
            Put ("base", "x" & LF & "b" & LF);
            Put ("oth", "x" & LF & "o" & LF);
            Both ("merge-file -p cur base oth", Merge => True);
            Assert (Read ("cur") = "x" & NUL & "z" & LF, "binary input");
         when Recursive_Base =>
            declare
               Expected : Unbounded_String;
            begin
               for Side of Sides loop
                  Choose (Side);
                  Seed ("1" & LF & "2" & LF & "3" & LF & "4" & LF & "5" & LF, Subject => "O");
                  Git ("checkout -qb x");
                  Seed ("1" & LF & "2" & LF & "3" & LF & "4" & LF & "5x" & LF, Subject => "a");
                  Git ("checkout -qb y main");
                  Seed ("1x" & LF & "2" & LF & "3" & LF & "4" & LF & "5" & LF, Subject => "b");
                  declare
                     A : constant String := Id ("x");
                     B : constant String := Id ("y");
                  begin
                     Git ("checkout -q x");
                     Git ("merge -q --no-ff " & B & " -m m1");
                     Git ("checkout -q y");
                     Git ("merge -q --no-ff " & A & " -m m2");
                     Git ("checkout -q x");
                     Seed ("1" & LF & "2" & LF & "3M1" & LF & "4" & LF & "5x" & LF, Subject => "c1");
                     Git ("checkout -q y");
                     Seed ("1x" & LF & "2" & LF & "3M2" & LF & "4" & LF & "5" & LF, Subject => "c2");
                     Git ("checkout -qf x");
                     Invoke ("merge-recursive " & (if A < B then A & " " & B else B & " " & A)
                             & " -- " & Id ("x") & " " & Id ("y"), -1);
                  end;
                  if Side = 'g' then
                     Expected := U (G ("ls-files -s"));
                  else
                     Assert (Str (Expected) = G ("ls-files -s"), "recursive index");
                  end if;
               end loop;
            end;
         when Staged_Merge =>
            Init ("mr");
            Seed (Subject => "base");
            Git ("branch other");
            Seed ("ours" & LF, Subject => "ours");
            Git ("checkout -q other");
            Seed ("theirs" & LF, Subject => "theirs");
            Git ("checkout -q main");
            Put ("staged", "DIRTY" & LF);
            Git ("add staged");
            Assert (Has (Output (CLI & " merge-resolve " & G ("merge-base main other")
                                 & " -- main other", Code => 2, Merge => True), "would be overwritten by merge"),
                    "staged merge precondition");
            Assert (G ("diff --cached --name-only") = "staged", "staged file");
         when Describe_Merge =>
            Init;
            Seed (Subject => "c1");
            Git ("tag -a v1 -m v1");
            Git ("checkout -qb feat");
            Seed ("b" & LF, "g", "c2");
            Git ("checkout -q main");
            Git ("merge -q --no-ff feat -m merge");
            Both ("describe", Code => 0);
         when Bare_Reflog =>
            Invoke ("init --bare b");
            Assert (G ("config -f b/config core.logallrefupdates", Code => 1) = "", "bare reflog");
         when Notes_Subject =>
            Init ("n");
            Seed ("x");
            Invoke ("notes add -m hello");
            Assert (G ("log --format=%s -1 refs/notes/commits") = "Notes added by 'git notes add'", "notes subject");
         when Missing_Config =>
            Init ("c");
            Assert (Output (CLI & " config unset no.such", Code => 5, Merge => True) = "", "unset diagnostic");
         when Tag_Checks =>
            Init;
            Seed ("x" & LF);
            declare
               procedure Check (Name, Tagger : String) is
               begin
                  Both ("mktag", "object " & Id & LF & "type commit" & LF & "tag " & Name & LF
                        & "tagger " & Tagger & LF, Merge => True);
               end Check;
            begin
               Check ("v1", "T <t@e> 1700000000 +0000");
               Check ("v1", "T 1700000000 +0000");
               Check ("v1", "T <t@e> 1700000000 +9999x");
               Check ("v1", "T <t@e> 1700000000");
               Check ("v 1", "T <t@e> 1700000000 +0000");
            end;
         when Tag_Write =>
            Select_Dir ("r");
            Both ("mktag", "object " & Id & LF & "type commit" & LF & "tag v1" & LF
                  & "tagger T <t@e> 1700000000 +0000" & LF, Code => 0);
         when Binary_Grep =>
            Init;
            Put ("b", "match" & NUL & "x match" & LF & "match two" & LF);
            Put ("t", "plain match" & LF);
            Save ("c");
            Both ("grep match");
            Both ("grep -n match");
            Both ("grep -c match");
            Both ("grep -l match");
            Both ("count-objects -H");
         when Mode_Diff =>
            Init ("d");
            Seed ("x" & LF & "y" & LF);
            Do_Run ("chmod +x f");
            Both ("diff");
            Git ("add f");
            Both ("diff --cached");
            Git ("commit -qm chmod", -1);
            Put ("f", "x" & LF & "Y" & LF);
            Both ("diff");
         when Modified_Files =>
            Init;
            Put ("f1", "a" & LF);
            Put ("f2", "b" & LF);
            Save ("c");
            D.Delete_File (Path ("f2"));
            Put ("f1", "X" & LF);
            Both ("ls-files -m");
         when Raw_Mode =>
            for I in 1 .. 4 loop
               Init ("d");
               Seed ("x" & LF);
               if I <= 2 then
                  Do_Run ("chmod +x f");
               end if;
               if I in 2 | 3 then
                  Put ("f", "Y");
               elsif I = 4 then
                  D.Delete_File (Path ("f"));
               end if;
               Both ("diff-files");
               Both ("diff-index HEAD");
            end loop;
         when Bisect_Order =>
            Init;
            for I in 1 .. 5 loop
               Put ("f", Img (I) & LF, More => True);
               Save ("c" & Img (I));
            end loop;
            declare
               Old : constant String := Id ("HEAD~3");
               Newer : constant String := Id;
            begin
               for Side of Sides loop
                  Tool := U (if Side = 'g' then "git" else CLI);
                  Invoke ("bisect start");
                  Invoke ("bisect bad " & Old);
                  declare
                     Message : constant String :=
                       Output (Str (Tool) & " bisect good " & Newer, Code => 1, Merge => True);
                  begin
                     Assert (Side = 'g' or else Has (Message, "not ancestors of the bad rev"), "bisect diagnostic");
                  end;
                  Invoke ("bisect reset", -1);
               end loop;
            end;
         when Batch_Nul =>
            Init;
            Seed ("hi" & LF);
            Both ("cat-file --batch-check -z", Id & NUL & Id ("HEAD:f") & NUL);
            Both ("cat-file --batch-check -Z", Id ("HEAD:f") & NUL & "nope" & NUL);
            Both ("cat-file --batch -Z", Id ("HEAD:f") & NUL);
         when Missing_Input =>
            Init;
            Git ("hash-object nope", 128);
            Assert (Trim (Output (CLI & " hash-object nope", Code => 128, Merge => True))
                    = "fatal: could not open 'nope' for reading: No such file or directory", "missing input");
            Git ("get-tar-commit-id", 128, "junk");
            Assert (Trim (Output (CLI & " get-tar-commit-id", "junk", 128, Merge => True))
                    = "fatal: git get-tar-commit-id: EOF before reading tar header: No such file or directory",
                    "short tar header");
         when Hash_Files =>
            Init ("h");
            Put ("a", "aaa" & LF);
            Put ("b", "bbb" & LF);
            Put ("c", "ccc" & LF);
            Both ("hash-object a b c");
            Assert (V ("hash-object a nope c", Code => 128) = G ("hash-object a"), "partial hash output");
         when Reinit =>
            Select_Dir ("i", Reset => True);
            Invoke ("init");
            Invoke ("init");
            Assert (Exists (".git"), "reinitialization");
         when Unrelated_Trees =>
            Init;
            Seed ("a", "x", "a");
            Git ("checkout -q --orphan other");
            Git ("rm -q -rf .");
            Seed ("b", "y", "b");
            declare
               Pair : constant String := Id ("main") & " " & Id;
            begin
               Both ("merge-tree --write-tree " & Pair, Status_Only => True, Code => 128);
               Both ("merge-tree --write-tree --allow-unrelated-histories " & Pair, Code => 0);
            end;
         when Ignore_Errors =>
            Init;
            Git ("check-ignore ''", 128);
            Assert (Has (Output (CLI & " check-ignore ''", Code => 128, Merge => True),
                         "empty string is not a valid pathspec"), "empty pathspec");
            Git ("check-ignore /etc/passwd", 128);
            Assert (Has (Output (CLI & " check-ignore /etc/passwd", Code => 128, Merge => True),
                         "is outside repository at"), "outside path");
         when Ref_Names =>
            Init;
            for Arg of P.Split_Arguments ("HEAD - @ main feat/x .bad") loop
               Both ("check-ref-format --branch " & Str (Arg), Status_Only => True);
            end loop;
            for Arg of P.Split_Arguments ("refs/heads/x/ /refs/heads/x refs/heads//x refs/heads/x") loop
               Both ("check-ref-format --normalize " & Str (Arg), Merge => True);
            end loop;
         when Merge_Diff =>
            Init;
            Seed ("a");
            Git ("checkout -qb feat");
            Seed ("b", "g", "c2");
            Git ("checkout -q main");
            Git ("merge -q --no-ff feat -m merge");
            Both ("diff-tree " & Id);
            Assert (V ("diff-tree " & Id) = "", "merge tree output");
            Both ("diff-tree " & Id ("HEAD~1"));
         when Move_Path =>
            for I in 1 .. 3 loop
               declare
                  Expected : Unbounded_String;
               begin
                  for Side of Sides loop
                     Choose (Side);
                     D.Create_Path (Path ("d/sub"));
                     Put ("d/f", "a");
                     Put ("d/sub/g", "b");
                     Put ("top", "c");
                     Save ("c");
                     case I is
                        when 1 => Invoke ("mv d d2");
                        when 2 => D.Create_Directory (Path ("existing")); Invoke ("mv d existing");
                        when others => Invoke ("mv top top2");
                     end case;
                     declare
                        State : constant String := G ("ls-files") & LF & Exists ("d")'Image;
                     begin
                        if Side = 'g' then
                           Expected := U (State);
                        else
                           Assert (State = Str (Expected), "mv state");
                        end if;
                     end;
                  end loop;
               end;
            end loop;
         when Rev_Zero =>
            Init;
            Put ("a", "A" & LF);
            Put ("b", "B" & LF);
            Save ("c");
            Git ("tag v1");
            Both ("rev-parse HEAD^0");
            Both ("name-rev HEAD^0");
            Do_Run ("rm -f a b");
            Assert (Trim (Output (CLI & " checkout-index a nope b", Code => 1, Merge => True))
                    = "git checkout-index: nope is not in the cache", "missing index entry");
            Assert (Exists ("a") and then Exists ("b"), "checkout continued");
            Put ("a", "X" & LF, More => True);
            Both ("diff-files -p");
         when Diff_Patch =>
            Init;
            Put ("a", "l1" & LF & "l2" & LF & "l3" & LF);
            Put ("gone", "del" & LF);
            Save ("c1");
            Git ("tag base");
            Seed ("l1" & LF & "CHANGED" & LF & "l3" & LF, "a", "c2");
            Put ("a", "WORK" & LF, More => True);
            D.Delete_File (Path ("gone"));
            Put ("added", "new" & LF);
            Put ("st", "s" & LF);
            Git ("add st");
            Both ("diff base");
            Both ("diff-index -p HEAD");
            Both ("diff-index -p --cached HEAD");
            Assert (V ("diff a") = G ("diff -- a"), "path diff");
         when Mail_Patch =>
            Init;
            Put ("a", "l1" & LF & "l2" & LF & "l3" & LF);
            D.Create_Directory (Path ("d"));
            Put ("d/b", "x" & LF);
            Save ("first commit");
            Put ("a", "l1" & LF & "L2" & LF & "l3" & LF & "l4" & LF);
            Git ("rm -q d/b");
            Put ("s.dat", "mode fixture" & LF);
            Do_Run ("chmod +x s.dat");
            Git ("add -A");
            Git ("commit -qm 'second commit' -m 'Body line.' -m 'More body.'");
            Put ("a", "l5" & LF, More => True);
            Save ("third commit");
            for Arg of P.Split_Arguments ("-1 -2 -3 -9 HEAD~2..HEAD HEAD~2..HEAD~1") loop
               Compare_Patch (Str (Arg));
            end loop;
            Do_Run ("mkdir go vo");
            Git ("format-patch -o go -2");
            Invoke ("format-patch -o vo -2");
            Assert (Output ("ls go") = Output ("ls vo"), "patch names");
            for Name of Lines (Output ("ls go")) loop
               Assert (Patch (Read ("go/" & Str (Name))) = Patch (Read ("vo/" & Str (Name))), Str (Name));
            end loop;
         when Rename_Diff =>
            Init;
            D.Create_Path (Path ("d/sub"));
            for I in 1 .. 20 loop
               Put ("d/sub/a.txt", Img (I) & " line" & LF, More => True);
            end loop;
            Put ("d/sub/b.txt", Read ("d/sub/a.txt"));
            Put ("top.txt", Read ("d/sub/a.txt"));
            Put ("mode.txt", Read ("d/sub/a.txt"));
            Save ("c1");
            Git ("mv d/sub/a.txt d/other.txt");
            Git ("mv top.txt d/sub/top.txt");
            Git ("mv d/sub/b.txt d/sub/a2.txt");
            Put ("d/sub/a2.txt", "1 line" & LF & "EDITED" & LF);
            for I in 3 .. 20 loop
               Put ("d/sub/a2.txt", Img (I) & " line" & LF, More => True);
            end loop;
            Do_Run ("chmod +x mode.txt");
            Save ("c2");
            for Opt of P.Split_Arguments ("'' --stat --name-status --name-only") loop
               Both ("diff " & Str (Opt) & " HEAD~1 HEAD");
            end loop;
            for Opt of P.Split_Arguments ("-M5 -M99% --no-renames") loop
               Both ("diff " & Str (Opt) & " --name-status HEAD~1 HEAD");
            end loop;
            Git ("config diff.renames false");
            Both ("diff --name-status HEAD~1 HEAD");
            Git ("config --unset diff.renames");
            Compare_Patch ("-1");
         when Binary_Patch =>
            Init;
            declare
               Prefix : constant String := "BIN" & NUL & ASCII.SOH & ASCII.STX & Character'Val (255);
               Expected : Unbounded_String;
            begin
               Put ("keep.txt", "keep" & LF);
               Put ("img.bin", Prefix & "data" & NUL & "here");
               Save ("base");
               Seed (Prefix & "CHANGED" & NUL & "tail", "img.bin", "changebin");
               Expected := U (Id ("HEAD^{tree}"));
               declare
                  Data : constant String := Output (CLI & " format-patch --stdout -1");
               begin
                  Assert (Has (Data, LF & "GIT binary patch" & LF) and then Has (Data, LF & "literal ")
                          and then not Has (Data, "Binary files"), "binary patch markers");
                  Assert (GNAT.Regpat.Match ("index [0-9a-f]{40,}\.\.[0-9a-f]{40,}", Data), "full index ids");
                  Put ("v.patch", Data);
               end;
               Init ("d2");
               Git ("fetch -q ../r main");
               Git ("reset -q --hard FETCH_HEAD~1");
               Git ("am ../r/v.patch");
               Assert (Id ("HEAD^{tree}") = Str (Expected), "binary patch tree");
            end;
         when Commit_Date =>
            Date := Null_Unbounded_String;
            Init;
            Put ("f.txt", "a" & LF);
            Invoke ("stage f.txt");
            declare
               Before : constant Integer := Integer'Value (Trim (Output ("date +%s")));
               function Timestamp (Line : String) return Integer is
                  Stop : constant Natural := S.Index (Line, " +");
                  Neg : constant Natural := S.Index (Line, " -");
                  Last : constant Natural := (if Stop > 0 then Stop else Neg) - 1;
                  Start : constant Natural := S.Index (Line (Line'First .. Last), " ", Ada.Strings.Backward);
               begin
                  return Integer'Value (Line (Start + 1 .. Last));
               end Timestamp;
            begin
               Invoke ("save -m c1");
               declare
                  After : constant Integer := Integer'Value (Trim (Output ("date +%s")));
               begin
                  Assert (Integer'Value (G ("log -1 --format=%ct")) in Before .. After, "commit timestamp");
                  Assert (Timestamp (Read (".git/logs/HEAD")) in Before .. After, "reflog timestamp");
                  Assert (Timestamp (V ("var GIT_COMMITTER_IDENT")) >= Before, "committer time");
               end;
            end;
         when Clone_Config =>
            D.Create_Directory (Path ("home"));
            Put ("home/.gitconfig", "[user]" & LF & HT & "name = Global Person" & LF
                 & HT & "email = global@example.invalid" & LF & "[secretsection]" & LF & HT & "marker = LEAKED" & LF);
            Env := U ("HOME=" & Quote (Path ("home")) & " GIT_CONFIG_GLOBAL=" & Quote (Path ("home/.gitconfig")));
            Init ("src");
            Seed ("a" & LF, "f.txt", "c1");
            Select_Dir;
            Invoke ("clone src dst");
            Git ("clone -q src gdst");
            declare
               Data : constant String := Read ("dst/.git/config");
            begin
               Assert (not Has (Data, "LEAKED") and then not Has (Data, "Global Person")
                       and then not Has (Data, "secretsection"), "global config leaked");
               Assert (Data = Read ("gdst/.git/config"), "clone config");
            end;
         when Mail_Split =>
            declare
               CRLF : constant String := ASCII.CR & LF;
            begin
               Do_Run ("mkdir -p M/cur M/new g o g2 o2 o3 o4 o5");
               Put ("M/cur/2", "From: a@b" & CRLF & "Subject: one" & CRLF & CRLF & "body" & CRLF);
               Put ("M/cur/10", "From: c@d" & LF & "Subject: two" & LF & LF & "body two" & LF);
               Put ("M/new/1", "From: e@f" & LF & "Subject: three" & LF & LF & "body 3" & LF);
               Put ("M/cur/.skip", "hidden" & LF);
               Assert (G ("mailsplit -og M") = V ("mailsplit -oo M"), "mail count");
               for I in 1 .. 3 loop
                  Assert (Read ("g/000" & Img (I)) = Read ("o/000" & Img (I)), "mail order");
               end loop;
               Put ("crlf.mbox", "From x Mon Sep 17 00:00:00 2001" & CRLF & "A: b" & CRLF & CRLF & "c" & CRLF);
               Git ("mailsplit --keep-cr -og2 crlf.mbox");
               Invoke ("mailsplit --keep-cr -oo2 crlf.mbox");
               Assert (Read ("g2/0001") = Read ("o2/0001"), "mail CRLF");
               Put ("empty.mbox", "");
               declare
                  Err : constant String := Output (CLI & " mailsplit -oo3 empty.mbox", Code => 1, Errors => True);
               begin
                  Assert (Has (Err, "error: empty mbox: 'empty.mbox'")
                          and then Has (Err, "error: cannot split patches from empty.mbox"), "empty mbox");
               end;
               Put ("bare.mbox", "not a from line" & LF & "blah" & LF);
               Assert (Has (Output (CLI & " mailsplit -oo4 bare.mbox", Code => 1, Errors => True),
                            "corrupt mailbox"), "invalid mailbox");
               Invoke ("mailsplit -b -oo5 bare.mbox");
            end;
         when Names =>
            Init;
            Seed (Subject => "c1");
            Git ("tag v1");
            Git ("checkout -qb side");
            Seed ("s" & LF, "g", "s1");
            Seed ("s" & LF & "s2" & LF, "g", "s2");
            Git ("checkout -q main");
            Seed ("a" & LF & "b" & LF, Subject => "c2");
            Git ("merge -q --no-ff side -m merge");
            Git ("tag -a v2 -m two");
            for Rev of Lines (G ("rev-list --all")) loop
               Both ("name-rev " & Str (Rev));
               Both ("name-rev --tags " & Str (Rev));
            end loop;
            Assert (Has (V ("name-rev " & Id ("side")), " tags/v2^2"), "side name");
         when Control_Paths =>
            Init;
            Put ("tab" & HT & "here.txt", "x");
            Put ("hi" & Character'Val (195) & Character'Val (169) & ".txt", "x");
            Put ("del" & ASCII.DEL & ".txt", "x");
            Put ("normal.txt", "y");
            Save ("c1");
            Both ("ls-files");
            Both ("ls-files -s");
            Put ("normal.txt", "z");
            Both ("ls-files -m");
         when Pick_Conflict =>
            Init;
            Seed ("base" & LF, "f.txt", "c1");
            Git ("checkout -qb feature");
            Seed ("feature" & LF, "f.txt", "featmod");
            Git ("checkout -q main");
            Seed ("mainside" & LF, "f.txt", "mainmod");
            Invoke ("cherry-pick feature", 1);
            Assert (Exists (".git/CHERRY_PICK_HEAD") and then Exists (".git/MERGE_MSG"), "cherry-pick state");
            Assert (S.Count (Output ("git ls-files -u"), [LF]) = 3, "index stages");
            Assert (G ("status --short") = "UU f.txt", "conflict status");
            Put ("f.txt", "resolved" & LF);
            Invoke ("stage f.txt");
            Invoke ("cherry-pick --continue");
            Assert (not Exists (".git/CHERRY_PICK_HEAD") and then not Exists (".git/MERGE_MSG"), "cleanup");
            Init ("e");
            Seed ("a" & LF, "f.txt", "c1");
            Git ("checkout -qb feature");
            Seed ("a" & LF & "b" & LF, "f.txt", "addb");
            Git ("checkout -q main");
            Invoke ("cherry-pick feature");
            declare
               Before : constant String := G ("rev-list --count HEAD");
            begin
               Invoke ("cherry-pick feature", 1);
               Assert (G ("rev-list --count HEAD") = Before, "empty cherry-pick");
            end;
            Assert (Exists (".git/CHERRY_PICK_HEAD"), "empty state");
            Invoke ("cherry-pick --abort");
            Assert (not Exists (".git/CHERRY_PICK_HEAD"), "abort cleanup");
         when Pending_Merge =>
            Init ("ff");
            Seed ("a" & LF, "f.txt", "c1");
            Git ("checkout -qb feature");
            Seed ("a" & LF & "b" & LF, "f.txt", "c2");
            Git ("checkout -q main");
            Invoke ("merge --no-commit feature");
            Assert (Id = Id ("feature") and then not Exists (".git/MERGE_HEAD")
                    and then G ("status --short") = "", "fast-forward");
            Select_Dir;
            Do_Run ("cp -a ff nf");
            Select_Dir ("nf");
            Git ("reset -q --hard HEAD~1");
            Invoke ("merge --no-ff --no-commit feature");
            Assert (Exists (".git/MERGE_HEAD"), "pending merge");
            Init ("md");
            for I in 1 .. 20 loop
               Put ("f.txt", Img (I) & " line" & LF, More => True);
            end loop;
            Save ("base");
            Git ("checkout -qb side");
            Git ("rm -q f.txt");
            Seed ("diff" & LF, "g.txt", "replace");
            Git ("checkout -q main");
            for I in 1 .. 20 loop
               Put ("f.txt", (if I = 3 then "EDIT" else Img (I) & " line") & LF, More => I /= 1);
            end loop;
            Save ("modify");
            declare
               Args : constant String := " merge-recursive " & G ("merge-base main side") & " -- main side";
               Ref : constant String := Output ("git" & Args, Code => 1, Merge => True);
            begin
               Git ("reset -q --hard main");
               Assert (Has (Ref, "CONFLICT (modify/delete): f.txt deleted in side")
                       and then Ref = Output (CLI & Args, Code => 1, Merge => True), "modify/delete diagnostic");
            end;
         when Checkout_Modes =>
            Init ("src");
            Put ("run.dat", "mode fixture" & LF);
            Do_Run ("chmod +x run.dat");
            Put ("p.txt", "plain" & LF);
            Save ("c1");
            Select_Dir;
            declare
               Old, Ignored : Natural;
               procedure Compare_Mode (Name : String) is
               begin
                  Assert (Output ("stat -c %a g/" & Name) = Output ("stat -c %a o/" & Name), Name & " mode");
               end Compare_Mode;
               procedure Check (Mask : Natural) is
               begin
                  if Hostkit.Fs.Set_Creation_Mask (Mask, Old) then
                     begin
                        Do_Run ("rm -rf g o");
                        Git ("clone -q src g");
                        Invoke ("clone src o");
                        Compare_Mode ("run.dat");
                        Compare_Mode ("p.txt");
                        Do_Run ("rm -f g/run.dat o/run.dat");
                        Git ("-C g checkout -- run.dat");
                        Select_Dir ("o");
                        Invoke ("restore run.dat");
                        Select_Dir;
                        Compare_Mode ("run.dat");
                     exception
                        when others =>
                           if not Hostkit.Fs.Set_Creation_Mask (Old, Ignored) then
                              raise Program_Error with "cannot restore file creation mask";
                           end if;
                           raise;
                     end;
                     Assert (Hostkit.Fs.Set_Creation_Mask (Old, Ignored), "restore mask");
                  end if;
               end Check;
            begin
               Check (8#002#);
               Check (8#022#);
            end;
         when Trailer_Edges =>
            Select_Dir ("t", Reset => True);
            Put ("m1.txt", "subj" & LF);
            Put ("m2.txt", "subj" & LF & LF & "body" & LF);
            Put ("m3.txt", "subj" & LF & LF & "Signed-off-by: A" & LF & HT & "cont" & LF & "  more" & LF);
            Put ("m4.txt", "subj" & LF & LF & "body" & LF & LF & "Signed-off-by: A <a@x>" & LF
                 & "---" & LF & " diff --git a/x b/x" & LF);
            Put ("m5.txt", [LF]);
            Put ("m6.txt", "");
            for I in 1 .. 6 loop
               declare
                  Name : constant String := " m" & Img (I) & ".txt";
               begin
                  for Opt of P.Split_Arguments ("'' --unfold --only-trailers --parse --only-input") loop
                     Both ("interpret-trailers " & Str (Opt) & Name, Merge => True);
                  end loop;
                  Both ("interpret-trailers --trailer 'X: y'" & Name, Merge => True);
                  Both ("interpret-trailers --where before --trailer 'X: y'" & Name, Merge => True);
               end;
            end loop;
         when Tree_Paths =>
            Init;
            D.Create_Path (Path ("d/sub"));
            Put ("a.txt", "a" & LF);
            Put ("d/x.txt", "x" & LF);
            Put ("d/sub/y.txt", "y" & LF);
            Put ("z.md", "z" & LF);
            Save ("c1");
            for Arg of P.Split_Arguments ("a.txt d d/sub d/x.txt d/sub/y.txt z.md nope '*.txt'") loop
               Both ("ls-tree HEAD " & Quote (Str (Arg)));
               Both ("ls-tree -r HEAD " & Quote (Str (Arg)));
            end loop;
            Put ("a.txt", "a2" & LF);
            Put ("d/x.txt", "x2" & LF);
            for Arg of P.Split_Arguments ("a.txt d/x.txt nope") loop
               Both ("diff-files -- " & Str (Arg));
            end loop;
            Both ("diff-files");
         when Remote_Refs =>
            Init ("src");
            Seed (Subject => "c1");
            Git ("tag v1.0");
            Git ("tag -a v2.0 -m two");
            Git ("branch feature");
            Git ("branch release/1");
            Select_Dir;
            for Opt of P.Split_Arguments ("'' --refs --tags '--tags --refs' --heads '--heads --refs'") loop
               Both ("ls-remote " & Str (Opt) & " src");
            end loop;
            for Arg of P.Split_Arguments ("'v1*' 'refs/tags/v*' feature 'release/*' '*/1' 'nope*' 'v?.0' '*.0'") loop
               Both ("ls-remote src " & Quote (Str (Arg)));
               Both ("ls-remote --refs src " & Quote (Str (Arg)));
            end loop;
         when Credential_Input =>
            Init;
            declare
               procedure Check (Data, Reason : String) is
                  R : constant Response := Exec (CLI & " credential fill", Data & LF);
               begin
                  Assert (R.Code = 128 and then Length (R.Stdout) = 0 and then Has (Str (R.Stderr), Reason), Reason);
               end Check;
            begin
               Check ("protocol=https" & LF, "missing host field");
               Check ("host=example.com" & LF, "missing protocol field");
               Check ("", "missing host field");
            end;
         when Merge_Exit =>
            Init;
            declare
               procedure Change (Text : String) is
               begin
                  Put ("a.txt", Text & LF);
                  Put ("b.txt", Text & LF);
                  Save (Text);
               end Change;
               procedure Check (Args : String; Status : Integer; Message : String := "") is
                  Err : constant String := Output (CLI & " merge-index " & Args, Code => Status, Errors => True);
               begin
                  Assert (Trim (Err) = Message, "merge-index diagnostics " & Args);
               end Check;
            begin
               Change ("base");
               Git ("checkout -qb side");
               Change ("s");
               Git ("checkout -q main");
               Change ("m");
               Git ("merge side", 1);
               Check ("../fail-merge -a", 128, "fatal: merge program failed");
               Check ("-q ../fail-merge -a", 1);
               Check ("-o ../fail-merge -a", 128, "fatal: merge program failed");
               Check ("-o -q ../fail-merge -a", 2);
               Assert (Has (Output (CLI & " merge-index ../fail-merge nope.txt", Code => 128, Errors => True),
                            "not in the cache"), "merge-index missing path");
            end;
         when Fetch_Head =>
            Init ("src");
            Seed (Subject => "c1");
            Git ("branch feature");
            Git ("branch other");
            Select_Dir;
            Git ("clone -q src g");
            Git ("clone -q src o");
            Select_Dir ("src");
            Put ("f", "b" & LF, More => True);
            Save ("c2");
            Select_Dir ("g");
            Git ("fetch origin");
            Select_Dir ("o");
            Invoke ("fetch origin");
            Select_Dir;
            Assert (Read ("g/.git/FETCH_HEAD") = Read ("o/.git/FETCH_HEAD"), "fetch heads");
         when Pack_Output =>
            Init;
            Seed ("l1" & LF, "f.txt", "c1");
            Put ("f.txt", "l2" & LF, More => True);
            Save ("c2");
            declare
               List, Pack_Data, Actual : Unbounded_String;
            begin
               for L of Lines (G ("rev-list --objects --all")) loop
                  Append (List, Slice (L, 1, 40) & LF);
               end loop;
               Pack_Data := U (Output ("git pack-objects --stdout", Str (List)));
               Init ("a");
               Put ("my.pack", Str (Pack_Data));
               Invoke ("index-pack -o custom.idx my.pack");
               Assert (Exists ("custom.idx") and then not Exists ("my.idx"), "custom index");
               Init ("b");
               Actual := U (Output (CLI & " index-pack --stdin", Str (Pack_Data)));
               Init ("bg");
               Assert (Output ("git index-pack --stdin", Str (Pack_Data)) = Str (Actual), "index-pack stdout");
            end;
         when Mail_Headers =>
            Select_Dir ("m", Reset => True);
            declare
               procedure Check (Mail : String) is
                  A : constant String := Output ("git mailinfo g.msg g.patch", Mail);
                  B : constant String := Output (CLI & " mailinfo v.msg v.patch", Mail);
               begin
                  Assert (A = B and then Read ("g.msg") = Read ("v.msg"), Mail);
               end Check;
            begin
               Check ("From: =?UTF-8?Q?Bj=C3=B6rn?= <b@x>" & LF
                      & "Subject: [PATCH 1/1] [RFC] Fix =?UTF-8?Q?=C3=A4?= thing" & LF & LF & "Body here." & LF);
               Check ("From: P <p@x>" & LF & "Date: Mon, 3 Jul 2023 10:00:00 +0000" & LF
                      & "Subject: =?UTF-8?B?QmFzZTY0IHN1YmplY3Q=?=" & LF & LF & "Body." & LF);
               Check ("From: N <n@x>" & LF & "Subject: plain" & LF & LF & "Body." & LF);
               Check ("From: A <a@x>" & LF & "Subject: re: RE: [PATCH] mixed" & LF & LF & "B." & LF);
               Check ("From: =?ISO-8859-1?Q?Caf=E9?= <c@x>" & LF
                      & "Subject: =?utf-8?q?lower_case?=" & LF & LF & "B." & LF);
            end;
         when Diff_Tool =>
            Init;
            Seed ("B" & LF, "f.txt", "c1");
            Put ("f.txt", "C" & LF);
            Git ("add f.txt");
            Put ("f.txt", "D" & LF);
            Fixture_Programs.Install (Path (".git/compare"), Fixture_Programs.Diff_Values);
            Git ("config difftool.x.cmd " & Quote (".git/compare ""$LOCAL"" ""$REMOTE"""));
            for Cached in Boolean loop
               declare
                  Args : constant String := " difftool -y " & (if Cached then "--cached " else "");
                  A : constant String := Output ("git" & Args & "-t x");
                  B : constant String := Output (CLI & Args & "--tool=x");
               begin
                  Assert (A = B and then Has (B, (if Cached then "LOCAL=B REMOTE=C" else "LOCAL=C REMOTE=D")), A & B);
               end;
            end loop;
         when Attribute_Operands =>
            Init;
            Put (".gitattributes", "*.txt text" & LF & "*.bin binary" & LF);
            Put ("a.txt", "x" & LF);
            Put ("b.bin", "y" & LF);
            Save ("c1");
            Both ("check-attr text binary a.txt", Merge => True, Code => 0);
            Both ("check-attr text binary -- a.txt b.bin", Merge => True, Code => 0);
            Both ("check-attr text nope.txt", Merge => True, Code => 0);
            Both ("check-attr -a a.txt b.bin", Merge => True, Code => 0);
         when Repo_Stop =>
            for I in 1 .. 2 loop
               Init ("r" & Img (I));
               Seed (Subject => "c1");
            end loop;
            Init ("cfg");
            Git ("config --add for-each.k ../r1");
            Git ("config --add for-each.k ../r2");
            declare
               Cmd : constant String := CLI & " for-each-repo --config=for-each.k -- rev-parse ";
               Good : constant String := Output (Cmd & "HEAD", Merge => True);
               Bad : constant Response := Exec (Cmd & "refs/heads/nope");
            begin
               Assert (S.Count (Good, [LF]) = 2, Good);
               Assert (Bad.Code /= 0 and then S.Count (Str (Bad.Stderr), [LF]) = 1, "stop after first error");
            end;
         when Merge_Groups =>
            Init;
            Seed (Subject => "c1");
            declare
               Key : constant String := Id & HT & HT;
               A : constant String := Key & "branch 'a' of U";
               B : constant String := Key & "branch 'b' of U";
               T : constant String := Key & "tag 't1' of U";
               procedure Check (Data : String) is
               begin
                  Put ("fh.txt", Data & LF);
                  Both ("fmt-merge-msg -F fh.txt", Merge => True);
               end Check;
            begin
               Check (A);
               Check (A & LF & B);
               Check (A & LF & B & LF & Key & "branch 'c' of U");
               Check (A & LF & T);
               Check (A & LF & T & LF & Key & "tag 't2' of U");
               Check (A & "1" & LF & B & "2");
               Check (Key & "U");
               Check (Key & "U" & LF & A);
               Check (Key & "branch 'a'");
               Check (Id & HT & "not-for-merge" & HT & "branch 'a' of U");
            end;
         when Commit_Graph =>
            declare
               Graph : constant String := ".git/objects/info/commit-graph";
            begin
               for C in Character range 'a' .. 'd' loop
                  Init ([C]);
                  Seed ("l1" & LF, "f.txt", "c1");
                  Put ("f.txt", "l2" & LF, More => True);
                  Save ("c2");
                  Git ("branch b1");
                  case C is
                     when 'a' =>
                        Invoke ("commit-graph write");
                        Assert (not Exists (Graph), "empty write");
                     when 'b' =>
                        Invoke ("commit-graph write --reachable");
                     when 'c' =>
                        Invoke ("maintenance run --task=pack-refs");
                        Assert (Exists (".git/packed-refs"), "packed refs");
                     when 'd' =>
                        Invoke ("maintenance run --task=commit-graph");
                  end case;
                  if C in 'b' | 'd' then
                     Assert (Exists (Graph), Graph);
                     Git ("commit-graph verify");
                  end if;
               end loop;
            end;
         when Hook_Config =>
            Init ("h");
            for C in Character range 'a' .. 'b' loop
               Fixture_Programs.Install (Path (".git/hook-" & C), Fixture_Programs.Config_Hook,
                                         (if C = 'a' then "CONFIG-A" else "CONFIG-B"));
               Git ("config hook." & C & ".event pre-commit");
               Git ("config hook." & C & ".command .git/hook-" & C);
            end loop;
            D.Create_Path (Path (".git/hooks"));
            Fixture_Programs.Install (Path (".git/hooks/pre-commit"), Fixture_Programs.File_Hook);
            Both ("hook run pre-commit", Merge => True, Code => 0);
            Fixture_Programs.Install (Path (".git/hook-c"), Fixture_Programs.Error_Hook);
            Git ("config hook.c.event pre-commit");
            Git ("config hook.c.command .git/hook-c");
            Invoke ("hook run pre-commit", 3);
            Init ("m");
            declare
               Data : constant String := "100644 blob " & G ("hash-object -w --stdin", "x" & LF) & HT & "a.txt" & LF;
               Err : constant String := Output (CLI & " mktree", Data & LF, 128, Errors => True);
            begin
               Assert (Has (Err, "blank line only valid in batch mode"), Err);
               Both ("mktree", Data, Code => 0);
            end;
         when Lfs_Pointer =>
            if P.Locate_Command ("git-lfs") /= "" then
               Init ("p");
               Put ("file.bin", "binary content here" & LF);
               Both ("lfs pointer --file=file.bin", Code => 0);
               Init ("s");
               Git ("lfs track '*.bin'");
               Put ("f.bin", "data" & LF);
               Save ("c1");
               Put ("f.bin", "changed" & LF);
               Both ("lfs status --porcelain", Code => 0);
               D.Delete_File (Path ("f.bin"));
               Both ("lfs status --porcelain", Code => 0);
            end if;
         when Multi_Index =>
            Init ("b");
            Seed (Subject => "c1");
            Git ("tag light");
            Git ("tag -a annot -m msg");
            Git ("branch feature");
            Git ("bundle create g.bundle --all");
            Invoke ("bundle create v.bundle --all");
            Assert (Output ("git bundle list-heads g.bundle") = Output ("git bundle list-heads v.bundle"), "heads");
            Git ("bundle verify v.bundle");
            Init ("m");
            Seed ("l1" & LF, "f.txt", "c1");
            Put ("f.txt", "l2" & LF, More => True);
            Save ("c2");
            Git ("repack -ad");
            Git ("multi-pack-index write");
            if Exists (".git/objects/pack/multi-pack-index") then
               Invoke ("multi-pack-index verify");
               Do_Run (Quote (Fixture_Programs.Tool) & " corrupt-index");
               Assert (Exec (CLI & " multi-pack-index verify").Code /= 0, "corrupt index accepted");
            end if;
         when Filter_History =>
            Env := U ("FILTER_BRANCH_SQUELCH_WARNING=1");
            for C of Sides loop
               Choose (C);
               D.Create_Directory (Path ("sub"));
               Seed ("a" & LF, "sub/f.txt", "c1");
               Put ("sub/f.txt", "b" & LF, More => True);
               Save ("c2");
               Seed ("r" & LF, "root.txt", "c3root");
               Put ("sub/f.txt", "c" & LF, More => True);
               Save ("c4");
               Invoke ("filter-branch -f --subdirectory-filter sub");
            end loop;
            Select_Dir;
            Assert (G ("-C g log --format=%s") = G ("-C v log --format=%s"), "subjects");
            Assert (G ("-C g rev-parse HEAD^{tree}") = G ("-C v rev-parse HEAD^{tree}"), "trees");
            Init ("p");
            Seed ("x" & LF, "f", "c1");
            Put ("f", "y" & LF, More => True);
            Save ("c2");
            Invoke ("gc");
            declare
               Found : Boolean := False;
            begin
               for L of Lines (Read (".git/objects/info/packs")) loop
                  Found := Found or else GNAT.Regpat.Match ("^P .*\.pack$", Str (L));
               end loop;
               Assert (Found and then Exists (".git/objects/info/commit-graph"), "gc metadata");
            end;
            Git ("commit-graph verify");
            Git ("fsck");
         when Author_Ident =>
            Date := U ("1577836800 +0000");
            Both ("var GIT_AUTHOR_IDENT", Code => 0);
         when Switch_Branch =>
            Date := U ("2020-01-01T00:00:00 +0000");
            declare
               Expected, Actual : Unbounded_String;
               procedure Switch (Args : String) is
               begin
                  Append (Actual, Output (Str (Tool) & " switch " & Args, Merge => True));
               end Switch;
            begin
               for C of Sides loop
                  Choose (C);
                  Git ("config gc.auto 0");
                  Seed (Subject => "c1");
                  Put ("f", "b" & LF, More => True);
                  Save ("c2");
                  Actual := Null_Unbounded_String;
                  Switch ("-c feature");
                  Switch ("-");
                  Switch ("feature");
                  Switch ("--detach HEAD~1");
                  Switch ("main");
                  Switch ("--detach HEAD");
                  if C = 'g' then
                     Expected := Actual;
                  else
                     Assert (Actual = Expected, Str (Actual) & Str (Expected));
                  end if;
               end loop;
            end;
         when Hook_Output =>
            Both ("hook run pre-commit -- a b", Merge => True);
            Invoke ("hook run pre-commit", 3);
            Both ("hook run post-commit", Merge => True, Code => 1);
            Invoke ("hook run post-commit --ignore-missing");
         when Maintenance =>
            Assert (Output (CLI & " maintenance run", Merge => True) = "", "unexpected maintenance output");
            Invoke ("maintenance run --task=gc --quiet");
            Git ("fsck --strict");
            Assert (S.Count (Output ("git log --oneline"), [LF]) = 2, "commit count");
            declare
               Bad : constant Response := Exec (CLI & " maintenance run --task=bogus", Merge => True);
            begin
               Assert (Bad.Code /= 0 and then Str (Lines (Str (Bad.Stdout)).First_Element)
                       = "error: 'bogus' is not a valid task", Str (Bad.Stdout));
            end;
         when Trailers =>
            Both ("interpret-trailers --trailer 'Reviewed-by: B <b@y>'",
                  "subject" & LF & LF & "body" & LF & LF & "Signed-off-by: A <a@x>" & LF, Merge => True);
            Both ("interpret-trailers --trailer 'Helped-by: D'",
                  "subject" & LF, Merge => True);
            Both ("interpret-trailers --trailer 'ack=E'",
                  "subject" & LF & LF & "Signed-off-by: A" & LF, Merge => True);
            Both ("interpret-trailers --only-trailers",
                  "subject" & LF & LF & "body" & LF & LF & "Signed-off-by: A" & LF & "Acked-by: B" & LF, Merge => True);
            Both ("interpret-trailers --parse",
                  "subject" & LF & LF & "body" & LF & LF & "Signed-off-by: A" & LF & "fold: a" & LF & " b" & LF,
                  Merge => True);
            Both ("interpret-trailers --where before --trailer 'X: 1'",
                  "subject" & LF & LF & "Signed-off-by: A" & LF, Merge => True);
            Both ("interpret-trailers --trailer 'Fixes:'",
                  "subject" & LF & LF & "Signed-off-by: A" & LF, Merge => True);
         when Stripspace =>
            Both ("stripspace ",
                  "a  " & LF & LF & LF & LF & "b" & HT & LF & LF & LF, Merge => True);
            Both ("stripspace ",
                  LF & LF & LF & "hello" & LF & LF & LF, Merge => True);
            Both ("stripspace ",
                  "x", Merge => True);
            Both ("stripspace -s",
                  "# comment" & LF & "text" & LF & "# another" & LF, Merge => True);
            Both ("stripspace -c",
                  "hello" & LF & LF & "world" & LF, Merge => True);
            Both ("stripspace -c",
                  "a  " & LF & LF & LF & LF & "b" & LF & LF, Merge => True);
            Both ("stripspace --strip-comments",
                  "  # kept" & LF & "text" & LF, Merge => True);
         when Ref_Format =>
            Both ("check-ref-format  'heads/main'", Status_Only => True);
            Both ("check-ref-format  'main'", Status_Only => True);
            Both ("check-ref-format --allow-onelevel 'main'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/.hidden'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/foo..bar'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/foo.lock'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/foo.'", Status_Only => True);
            Both ("check-ref-format  'refs/heads./x'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/foo~1'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/@'", Status_Only => True);
            Both ("check-ref-format  '@'", Status_Only => True);
            Both ("check-ref-format  'refs/heads/*'", Status_Only => True);
            Both ("check-ref-format --refspec-pattern 'refs/heads/*'", Status_Only => True);
            Both ("check-ref-format --refspec-pattern 'refs/heads/**'", Status_Only => True);
            Both ("check-ref-format --normalize 'refs/heads//foo'", Merge => True);
            Both ("check-ref-format --branch main", Merge => True);
         when Tree_Objects =>
            declare
               A : constant String := "100644 blob " & G ("hash-object --stdin -w", "hello") & HT;
               B : constant String := "100644 blob " & G ("hash-object --stdin -w", "world") & HT;
               Sub : constant String := G ("mktree", A & "inner" & LF);
            begin
               Both ("mktree", A & "f" & LF, Merge => True);
               Both ("mktree", B & "b" & LF & A & "a" & LF, Merge => True);
               Both ("mktree", "040000 tree " & Sub & HT & "foo" & LF & A & "foo.txt" & LF, Merge => True);
               Both ("mktree", "0" & A & "z" & LF, Merge => True);
            end;
         when Tag_Objects =>
            declare
               Prefix : constant String := "object " & Id & LF & "type ";
               Tail : constant String := LF & "tag v1" & LF & "tagger T <t@e> 1600000000 +0000" & LF & LF & "msg" & LF;
            begin
               Both ("mktag", Prefix & "commit" & Tail, Code => 0);
               Assert (Exec (CLI & " mktag", Prefix & "blob" & Tail).Code /= 0, "accepted wrong type");
            end;
         when Merge_Message =>
            declare
               A : constant String := Id ("feature") & HT & HT & "branch 'feature'";
               B : constant String := Id ("topic") & HT & HT & "branch 'topic'";
               T : constant String := Id ("v1") & HT & HT & "tag 'v1'";
               Repo : constant String := " of ../repo";
               procedure Check (Data : String) is
               begin
                  Both ("fmt-merge-msg", Data & LF, Merge => True);
               end Check;
            begin
               Check (A & Repo);
               Check (A);
               Check (A & Repo & LF & B & Repo);
               Check (A & LF & B);
               Check (A & Repo & "A" & LF & B & Repo & "B");
               Check (T);
               Check (A & LF & T);
               Check (Id ("feature") & HT & "not-for-merge" & HT & "branch 'feature'" & LF & B);
            end;
         when Archive_Id =>
            Put ("g.tar", Output ("git archive --format=tar HEAD"));
            Invoke ("archive HEAD --output v.tar");
            declare
               Commit : constant String := Id;
            begin
               Assert (V ("get-tar-commit-id", Read ("g.tar")) = Commit, "Git archive");
               Assert (V ("get-tar-commit-id", Read ("v.tar")) = Commit, "Version archive");
               Assert (G ("get-tar-commit-id", Read ("v.tar")) = Commit, "Git readback");
               Do_Run ("tar cf plain.tar f");
               Assert (Exec (CLI & " get-tar-commit-id", Read ("plain.tar")).Code /= 0, "plain archive");
            end;
         when Plumbing_Diff =>
            declare
               Trees : constant String := Id ("HEAD~1^{tree}") & " " & Id ("HEAD^{tree}");
            begin
               Both ("diff-tree -r " & Trees, Merge => True);
               Both ("diff-tree " & Trees, Merge => True);
            end;
            Both ("diff-tree -r HEAD", Merge => True);
            Both ("diff-tree -r --root HEAD~1", Merge => True);
            Both ("diff-index --cached HEAD", Merge => True);
            Both ("diff-files", Merge => True);
            Put ("f", "a" & LF & "b" & LF & "c" & LF);
            D.Delete_File (Path ("g"));
            Put ("h", "z" & LF);
            Both ("diff-files", Merge => True);
            Both ("diff-index HEAD", Merge => True);
            Git ("add -A");
            Both ("diff-index --cached HEAD", Merge => True);
            Both ("diff-index HEAD", Merge => True);
         when Replace_Blob =>
            declare
               A : constant String := G ("hash-object -w --stdin", "AAA" & LF);
               B : constant String := G ("hash-object -w --stdin", "BBB" & LF);
            begin
               Invoke ("replace " & A & " " & B);
               Both ("replace");
               Both ("replace --format=medium");
               Both ("replace --format=long");
               Assert (V ("cat-file -p " & A) = "BBB", "replacement");
               Env := U ("GIT_NO_REPLACE_OBJECTS=1");
               Assert (V ("cat-file -p " & A) = "AAA", "original");
               Env := Null_Unbounded_String;
               Assert (V ("replace -d " & A) = "Deleted replace ref '" & A & "'", "delete");
               Assert (Exec (CLI & " replace -d " & A).Code /= 0, "double delete");
            end;
         end case;
      end Cases;
   begin
      Cases;
      Version.Test_Support.Cleanup (Scratch);
   exception
      when others =>
         Version.Test_Support.Cleanup (Scratch);
         raise;
   end Run;
end Integration_Scenarios;
