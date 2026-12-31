with GNAT.SHA1;
with Hostkit.Process;
with Fixture_Programs;
with GNAT.OS_Lib;
with Ada.Directories;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Project_Tools.Files;
with Project_Tools.Processes;

package body Native_Comparisons is
   package D renames Ada.Directories;
   package F renames Project_Tools.Files;
   package P renames Project_Tools.Processes;
   function A (Value : String) return Unbounded_String renames P.Argument;
   LF : constant Character := ASCII.LF;

   function Number (N : Integer) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Both));

   function Run (Base : String; Test : Scenario; Reference : Boolean) return String is
      Start : constant String := D.Current_Directory;
      Root : constant String := Base & (if Reference then "/g" else "/v");
      Git : constant String := P.Locate_Command ("git");
      CLI : constant String := Start & "/bin/main";
      Tool : constant String :=
        (if Reference then Git elsif D.Exists (CLI & ".exe") then CLI & ".exe" else CLI);
      Env : constant String := P.Locate_Command ("env");
      Stamp : Natural := 1_000_000_000;
      Transcript : Unbounded_String;

      procedure Record_Line (Text : String) is
      begin
         Append (Transcript, Text & LF);
      end Record_Line;

      --  Keep stdin and captured bytes outside the test working tree.
      function Execute
        (Program : String; Args : P.Argument_Items; Input : String := ""; Merge_Error : Boolean := True)
         return P.Captured_Process
      is
         Date : constant String := Number (Stamp) & " +0000";
         Values : Hostkit.String_Vectors.Vector :=
           [A ("LC_ALL=C"), A ("GIT_CONFIG_NOSYSTEM=1"), A ("GIT_CONFIG_GLOBAL=/dev/null"),
            A ("GIT_AUTHOR_NAME=T"), A ("GIT_COMMITTER_NAME=T"), A ("GIT_AUTHOR_EMAIL=t@t"),
            A ("GIT_COMMITTER_EMAIL=t@t"), A ("EDITOR=true"), A ("GIT_CONFIG_COUNT=1"),
            A ("GIT_CONFIG_KEY_0=init.defaultBranch"), A ("GIT_CONFIG_VALUE_0=main"),
            A ("GIT_AUTHOR_DATE=" & Date), A ("GIT_COMMITTER_DATE=" & Date),
            A ("FILTER_BRANCH_SQUELCH_WARNING=1"), A (Program)];
         Outcome : Hostkit.Process.Process_Outcome;
         Stdout : constant String := Base & "/stdout";
      begin
         for Arg of Args loop
            Values.Append (Arg);
         end loop;
         F.Write_Raw_File (Base & "/stdin", Input);
         Outcome := Hostkit.Process.Run_Captured
           (Env, Values, Stdin_Path => Base & "/stdin", Stdout_Path => Stdout,
            Stderr_Path => (if Merge_Error then Stdout else Base & "/stderr"), Timeout_Ms => 15_000);
         if not Outcome.Started or else Outcome.Timed_Out then
            raise Program_Error with "could not complete " & Program & " "
              & (if Args'Length = 0 then "" else To_String (Args (Args'First)));
         end if;
         return (Status => Outcome.Exit_Status, Output => A (F.Read_Raw_File (Stdout)));
      end Execute;

      function Output (Program : String; Args : P.Argument_Items; Input : String := "") return String is
         Result : constant P.Captured_Process := Execute (Program, Args, Input, Merge_Error => False);
      begin
         if Result.Status /= 0 then
            raise Program_Error with "command failed " & Program & " " & F.Read_Raw_File (Base & "/stderr");
         end if;
         return To_String (Result.Output);
      end Output;

      function First_Line (Text : String) return String is
         Stop : constant Natural := Ada.Strings.Fixed.Index (Text, [LF]);
      begin
         return (if Stop = 0 then Text else Text (Text'First .. Stop - 1));
      end First_Line;

      procedure Select_Lines (Text, Pattern : String; Matching : Boolean := True) is
         Start_At : Positive := Text'First;
      begin
         for I in Text'First .. Text'Last + 1 loop
            if I > Text'Last or else Text (I) = LF then
               if Start_At <= Text'Last
                 and then (Ada.Strings.Fixed.Index (Text (Start_At .. I - 1), Pattern) /= 0) = Matching
               then
                  Record_Line (Text (Start_At .. I - 1));
               end if;
               Start_At := I + 1;
            end if;
         end loop;
      end Select_Lines;

      procedure Setup (Args : P.Argument_Items) is
         Result : constant P.Captured_Process := Execute (Git, Args);
      begin
         if Result.Status /= 0 then
            raise Program_Error with "Git setup failed " & To_String (Result.Output);
         end if;
      end Setup;

      procedure Compare (Args : P.Argument_Items; With_Status : Boolean := True) is
         Result : constant P.Captured_Process := Execute (Tool, Args);
      begin
         if With_Status then
            Append (Transcript, "$");
            for Arg of Args loop
               Append (Transcript, " " & To_String (Arg));
            end loop;
            Append (Transcript, LF);
         end if;
         Append (Transcript, Result.Output);
         if With_Status then
            Record_Line ("[rc=" & Number (Result.Status) & "]");
         end if;
      end Compare;

      procedure Init (Dir : String) is
      begin
         D.Create_Path (Dir);
         D.Set_Directory (Dir);
         Setup ([A ("init"), A ("-q")]);
      end Init;

      procedure Commit (Message : String; Data : String := "") is
      begin
         F.Write_Raw_File ("f", (if Data /= "" then Data else
                            (if D.Exists ("f") then F.Read_Raw_File ("f") else "") & Message & LF));
         Setup ([A ("add"), A ("f")]);
         Setup ([A ("commit"), A ("-q"), A ("-m"), A (Message)]);
         Stamp := Stamp + 60;
      end Commit;

      procedure Save_All (Title : String) is
      begin
         Setup ([A ("add"), A ("-A")]);
         Setup ([A ("commit"), A ("-q"), A ("-m"), A (Title)]);
      end Save_All;

      procedure Switch (Name : String; Create : Boolean := False) is
      begin
         if Create then
            Setup ([A ("checkout"), A ("-q"), A ("-b"), A (Name)]);
         else
            Setup ([A ("checkout"), A ("-q"), A (Name)]);
         end if;
      end Switch;

      procedure Stages is
         Result : constant P.Captured_Process := Execute (Git, [A ("ls-files"), A ("-u")]);
      begin
         if Result.Status /= 0 then
            raise Program_Error with To_String (Result.Output);
         end if;
         Append (Transcript, Result.Output);
      end Stages;

      procedure Rename_Case (Mode : String) is
         procedure Change (Renamed : Boolean; Data : String) is
         begin
            if Renamed then
               Setup ([A ("mv"), A ("old.txt"), A ("new.txt")]);
            end if;
            F.Write_Raw_File ((if Renamed then "new.txt" else "old.txt"), Data);
         end Change;
         Result : P.Captured_Process;
      begin
         Init (Root & "/" & Mode);
         Change (False, "alpha" & LF & "beta" & LF & "gamma" & LF & "delta" & LF);
         Save_All ("base");
         Switch ("feature", True);
         Change (Mode in "theirsren" | "sameren", "alpha" & LF & "beta" & LF &
                   (if Mode = "ws" then "gamma" & LF & "DELTA2" else "gamma-feature" & LF & "delta") & LF);
         Save_All ("feature");
         Switch ("main");
         Change (Mode in "oursren" | "sameren", "alpha" & LF &
                   (if Mode = "ws" then "beta   " & ASCII.HT else "beta-main") & LF & "gamma" & LF & "delta" & LF);
         Save_All ("main");
         Result := (if Mode = "ws" then Execute (Tool, [A ("merge"), A ("-Xignore-space-change"), A ("feature")])
                    else Execute (Tool, [A ("merge"), A ("feature")]));
         Record_Line (Mode & Number (Result.Status));
         if D.Exists ("new.txt") then
            Append (Transcript, F.Read_Raw_File ("new.txt"));
         end if;
         if D.Exists ("old.txt") then
            Append (Transcript, F.Read_Raw_File ("old.txt"));
         end if;
         Stages;
      end Rename_Case;

      procedure Merge_Case (Mode : String) is
         Result : P.Captured_Process;
         CRLF : constant String := ASCII.CR & LF;
      begin
         Init (Root & "/" & Mode);
         if Mode = "driver" then
            Fixture_Programs.Install (".git/merge-driver", Fixture_Programs.Merge_Driver);
            F.Write_Raw_File (".gitattributes", "* merge=custom" & LF);
            Setup ([A ("config"), A ("merge.custom.driver"), A (".git/merge-driver %B %A")]);
            Setup ([A ("add"), A (".gitattributes")]);
            Commit ("base", "base" & LF);
            Switch ("feat", True);
            Commit ("feat", "theirs" & LF);
            Switch ("main");
            Commit ("main", "ours" & LF);
         elsif Mode in "crlf" | "renorm" then
            if Mode = "crlf" then
               Setup ([A ("config"), A ("core.eol"), A ("crlf")]);
            end if;
            Commit ("base", "a" & LF & "b" & LF & "c" & LF);
            Switch ("feat", True);
            Commit ("feat", "a" & CRLF & "b2" & CRLF & "c" & CRLF);
            Switch ("main");
            Commit ("main", "a" & LF & "b" & LF & "c2" & LF);
            F.Write_Raw_File (".gitattributes", "* text=auto" & LF);
            Save_All ("attrs");
            Setup ([A ("config"), A ("merge.renormalize"), A ("true")]);
         else
            F.Write_Raw_File ("f", "a" & LF & "b" & LF & "c" & LF & "d" & LF & "e" & LF);
            F.Write_Raw_File ("g", "1" & LF & "2" & LF & "3" & LF & "4" & LF & "5" & LF);
            Save_All ("base");
            Switch ("feat", True);
            F.Write_Raw_File ("f", "a" & LF & "b" & LF & "c" & LF & "d" & LF & "E2" & LF);
            F.Write_Raw_File ("g", "1" & LF & "T2" & LF & "3" & LF & "4" & LF & "5" & LF);
            Save_All ("feat");
            Switch ("main");
            F.Write_Raw_File ("f", "A2" & LF & "b" & LF & "c" & LF & "d" & LF & "e" & LF);
            F.Write_Raw_File ("g", "1" & LF & "O2" & LF & "3" & LF & "4" & LF & "5" & LF);
            Save_All ("main");
         end if;
         Result := Execute (Tool, [A ("merge"), A ("feat")]);
         Record_Line (Mode);
         Append (Transcript, Result.Output);
         Record_Line ("rc=" & Number (Result.Status));
         Append (Transcript, F.Read_Raw_File ("f"));
         Stages;
      end Merge_Case;

      procedure Conflict (Style : String) is
         N : constant String := (if Style = "crlf" then ASCII.CR & LF else String'(1 => LF));
         Short : constant Boolean := Test = Rerere;
         Merge : P.Captured_Process;
      begin
         Init (Root & "/" & Style);
         Setup ([A ("config"), A ("rerere.enabled"), A ("true")]);
         Commit ("base", "a" & N & "b" & N & "c" & N & (if Short then "" else "d" & N & "e" & N));
         Setup ([A ("checkout"), A ("-q"), A ("-b"), A ("feat")]);
         Commit ("feat", (if Short then "a" & N & "FEAT" & N & "c" & N else
                            "a" & N & "B2" & N & "c" & N & "d" & N & "E2" & N & "TAIL" & N));
         Setup ([A ("checkout"), A ("-q"), A ("main")]);
         Commit ("main", (if Short then "a" & N & "MAIN" & N & "c" & N else
                            "a" & N & "B3" & N & "c" & N & "d" & N & "E2" & N));
         if Style = "ours" then
            Merge := Execute (Tool, [A ("merge"), A ("-Xours"), A ("feat")]);
         else
            if Style /= "crlf" and then not Short then
               Setup ([A ("config"), A ("merge.conflictStyle"), A (Style)]);
            end if;
            Merge := Execute (Tool, [A ("merge"), A ("feat")]);
         end if;
         Record_Line ("merge rc=" & Number (Merge.Status));
         if Short then
            Record_Line ("status:");
            Compare ([A ("rerere"), A ("status")], False);
            Record_Line ("remaining:");
            Compare ([A ("rerere"), A ("remaining")], False);
            Compare ([A ("rerere"), A ("clear")], False);
            Record_Line (if D.Exists (".git/MERGE_RR") then "MERGE_RR-present" else "MERGE_RR-gone");
         else
            Record_Line ("== " & Style & " file:");
            Append (Transcript, F.Read_Raw_File ("f"));
            Record_Line ("== " & Style & " stages:");
            Stages;
            Record_Line ("== " & Style & " rerere diff:");
            Compare ([A ("rerere"), A ("diff")], False);
            Record_Line ("== " & Style & " rr-cache:");
            if D.Exists (".git/rr-cache") then
               declare
                  package Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
                  Entries : Sets.Set;
                  procedure Collect (Item : D.Directory_Entry_Type) is
                     Name : constant String := D.Simple_Name (Item);
                  begin
                     if Name (Name'First) /= '.' then
                        Entries.Include (Name);
                     end if;
                  end Collect;
               begin
                  D.Search (".git/rr-cache", "*", [others => True], Collect'Access);
                  for Name of Entries loop
                     Record_Line (Name);
                  end loop;
                  for Name of Entries loop
                     declare
                        Path : constant String := ".git/rr-cache/" & Name & "/preimage";
                     begin
                        if D.Exists (Path) then
                           Append (Transcript, F.Read_Raw_File (Path));
                        end if;
                     end;
                  end loop;
               end;
            end if;
         end if;
      end Conflict;
   begin
      case Test is
         when Status_Blame =>
            Init (Root);
            D.Create_Path ("partial");
            F.Write_Raw_File ("partial/tracked", "p" & LF);
            Setup ([A ("add"), A ("partial/tracked")]);
            Commit ("c1", "one" & LF & "two" & LF & "three" & LF);
            Commit ("c2", "one" & LF & "TWO" & LF & "three" & LF & "four" & LF);
            Commit ("c3", F.Read_Raw_File ("f") & "five" & LF);
            GNAT.OS_Lib.Set_Executable ("f");
            D.Create_Path ("ud/deep");
            F.Write_Raw_File ("ud/f1", "a" & LF);
            F.Write_Raw_File ("ud/deep/f2", "b" & LF);
            F.Write_Raw_File ("loose", "c" & LF);
            F.Write_Raw_File ("partial/new", "q" & LF);
            declare
               Ren, Rewrite : Unbounded_String;
            begin
               for I in 0 .. 7 loop
                  Append (Ren, "r" & Number (I) & LF);
                  Append (Rewrite, "w" & Number (I) & LF);
               end loop;
               F.Write_Raw_File ("ren.txt", To_String (Ren));
               F.Write_Raw_File ("rw.txt", To_String (Rewrite));
            end;
            Setup ([A ("add"), A ("ren.txt"), A ("rw.txt")]);
            Setup ([A ("commit"), A ("-q"), A ("-a"), A ("-m"), A ("c4")]);
            Setup ([A ("mv"), A ("ren.txt"), A ("ren_new.txt")]);
            F.Write_Raw_File ("ren_new.txt", F.Read_Raw_File ("ren_new.txt") & "dirty" & LF);
            Setup ([A ("mv"), A ("rw.txt"), A ("rw_new.txt")]);
            F.Write_Raw_File ("rw_new.txt", "zzz" & LF & "zzz" & LF & "zzz" & LF);
            Setup ([A ("add"), A ("rw_new.txt")]);
            Compare ([A ("blame"), A ("f")]);
            Compare ([A ("status"), A ("--porcelain")]);
            Compare ([A ("status"), A ("--porcelain"), A ("-uall")]);
         when Diff_Engine =>
            Init (Root);
            D.Create_Path ("d");
            F.Write_Raw_File ("d/g", "inner" & LF);
            Setup ([A ("add"), A ("d/g")]);
            declare
               First : constant String := "def a():" & LF & "    x = 1" & LF & LF & "    if x:" & LF
                 & "        return 1" & LF & LF & "    return 0" & LF & LF;
               Last : constant String := "def b():" & LF & "    y = 2" & LF & LF & "    return y" & LF;
               Added : constant String := "def NEW():" & LF & "    z = 9" & LF & LF & "    return z" & LF & LF;
            begin
               Commit ("c1", First & Last);
               Commit ("c2", First & Added & Last);
            end;
            Compare ([A ("diff"), A ("HEAD~1"), A ("HEAD")]);
            Compare ([A ("diff"), A ("-U0"), A ("HEAD~1"), A ("HEAD")]);
            Compare ([A ("log"), A ("-p")]);
            Compare ([A ("show"), A ("HEAD:d/g")]);
            Compare ([A ("show"), A ("HEAD:d")]);
            Compare ([A ("rev-parse"), A ("--is-inside-work-tree")]);
         when Rename_Merge =>
            Rename_Case ("oursren");
            Rename_Case ("theirsren");
            Rename_Case ("sameren");
            Rename_Case ("ws");
         when Merge_Classes =>
            Merge_Case ("automerge");
            Merge_Case ("driver");
            Merge_Case ("renorm");
            Merge_Case ("crlf");
         when Merge_File =>
            D.Create_Path (Root);
            D.Set_Directory (Root);
            declare
               Base_Lines : constant String := "l1" & LF & "l2" & LF & "l3" & LF & "l4" & LF & "l5" & LF;
               Ours : constant String := "l1" & LF & "O2" & LF & "l3" & LF & "l4" & LF & "l5" & LF;
               Gap : constant String := LF & "c1" & LF & "c2" & LF & "c3" & LF;
            begin
               F.Write_Raw_File ("b1", Base_Lines);
               F.Write_Raw_File ("b2", Base_Lines);
               F.Write_Raw_File ("o1", Ours);
               F.Write_Raw_File ("o2", Ours);
               F.Write_Raw_File ("t1", "l1" & LF & "l2" & LF & "l3" & LF & "T4" & LF & "l5" & LF);
               F.Write_Raw_File ("t2", "l1" & LF & "T2" & LF & "l3" & LF & "l4" & LF & "l5" & LF);
               F.Write_Raw_File ("b3", "A" & Gap & "Z" & LF);
               F.Write_Raw_File ("o3", "OA" & Gap & "OZ" & LF);
               F.Write_Raw_File ("t3", "TA" & Gap & "TZ" & LF);
            end;
            Compare ([A ("merge-file"), A ("-p"), A ("o1"), A ("b1"), A ("t1")]);
            Compare ([A ("merge-file"), A ("-p"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("-L"), A ("mine"), A ("-L"), A ("orig"), A ("-L"),
                      A ("yours"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("--diff3"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("--ours"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("--theirs"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("--union"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("--marker-size=5"), A ("o2"), A ("b2"), A ("t2")]);
            Compare ([A ("merge-file"), A ("-p"), A ("o3"), A ("b3"), A ("t3")]);
         when Bisect_Run =>
            Init (Root);
            for I in 1 .. 7 loop
               Stamp := 1_767_225_600 + (I - 1) * 86_400;
               Commit ("c" & Number (I), "v" & Number (I) & LF);
            end loop;
            Fixture_Programs.Install ("bisect-test", Fixture_Programs.Bisect);
            Compare ([A ("bisect"), A ("start"), A ("HEAD"), A ("HEAD~6")]);
            Compare ([A ("bisect"), A ("run"), A ("./bisect-test")]);
            Compare ([A ("bisect"), A ("reset")]);
            declare
               Log : constant String := Output (Git, [A ("log"), A ("-p")]);
            begin
               Append (Transcript, Output (Tool, [1 => A ("patch-id")], Log));
               Append (Transcript, Output (Tool, [A ("patch-id"), A ("--stable")], Log));
            end;
         when Queries =>
            Init (Root & "/up");
            F.Write_Raw_File ("a", "a");
            Save_All ("a");
            Setup ([A ("tag"), A ("-a"), A ("v1"), A ("-m"), A ("t1")]);
            Setup ([A ("tag"), A ("light")]);
            Setup ([A ("branch"), A ("dev")]);
            Init (Root & "/w");
            D.Create_Path ("sub");
            F.Write_Raw_File ("f.txt", "x" & LF);
            F.Write_Raw_File ("sub/g.txt", "y" & LF);
            F.Write_Raw_File ("sub/h.bin", "z" & LF);
            F.Write_Raw_File (".gitattributes", "*.txt text -diff foo=bar" & LF & "*.bin binary" & LF
                              & "[attr]mymacro text merge=custom" & LF);
            F.Write_Raw_File ("sub/.gitattributes", "sub/*.txt eol=lf other" & LF & "h.bin mymacro !diff" & LF);
            F.Write_Raw_File (".mailmap", "Real Name <real@x> <old@x>" & LF & "Only <only@x>" & LF
                              & "Named <n@x> Old Named <on@x>" & LF);
            Save_All ("w");
            Compare ([A ("ls-remote"), A ("../up")]);
            Compare ([A ("ls-remote"), A ("--heads"), A ("../up")]);
            Compare ([A ("ls-remote"), A ("--tags"), A ("../up")]);
            Compare ([A ("check-attr"), A ("text"), A ("diff"), A ("foo"), A ("--"), A ("f.txt"),
                      A ("sub/g.txt"), A ("sub/h.bin"), A ("nofile.txt")]);
            Compare ([A ("check-attr"), A ("-a"), A ("f.txt"), A ("sub/h.bin"), A ("sub/g.txt")]);
            Compare ([A ("check-mailmap"), A ("Old <old@x>"), A ("Whoever <only@x>"),
                      A ("Old Named <on@x>"), A ("Other <on@x>"), A ("Nobody <nb@x>")]);
            Setup ([A ("config"), A ("--add"), A ("my.repos"), A (Root & "/w")]);
            Compare ([A ("for-each-repo"), A ("--config=my.repos"), A ("rev-parse"), A ("--abbrev-ref"), A ("HEAD")]);
         when Subtree =>
            Init (Root & "/lib");
            F.Write_Raw_File ("f.txt", "one" & LF);
            Save_All ("lib c1");
            F.Write_Raw_File ("f.txt", "two" & LF);
            Save_All ("lib c2");
            Init (Root & "/main");
            F.Write_Raw_File ("app.txt", "app" & LF);
            Save_All ("app c1");
            declare
               Added : constant P.Captured_Process := Execute
                 (Tool, [A ("subtree"), A ("add"), A ("--prefix=v/lib"), A ("../lib"), A ("main")]);
               Text : constant String := To_String (Added.Output);
               First : Positive := Text'First;
            begin
               for I in Text'First .. Text'Last + 1 loop
                  if I > Text'Last or else Text (I) = LF then
                     declare
                        Line : constant String := Text (First .. I - 1);
                     begin
                        if Ada.Strings.Fixed.Index (Line, "From ") /= First
                          and then Ada.Strings.Fixed.Index (Line, "FETCH_HEAD") = 0
                        then
                           Record_Line (Line);
                        end if;
                     end;
                     First := I + 1;
                  end if;
               end loop;
            end;
            F.Write_Raw_File ("v/lib/f.txt", "three" & LF);
            Save_All ("local edit");
            F.Write_Raw_File ("app.txt", "app2" & LF);
            Save_All ("app c2");
            Append (Transcript, Output (Tool, [A ("subtree"), A ("split"), A ("--prefix=v/lib"), A ("-b"), A ("out")]));
            if Ada.Strings.Fixed.Index (F.Read_Raw_File (Base & "/stderr"), "Created branch 'out'") /= 0 then
               Record_Line ("Created branch 'out'");
            end if;
            Append (Transcript, Output (Git, [A ("log"), A ("--format=%H %T %P %an %ae %ad %cn %ce %cd %s"),
                                             A ("out")]));
            Append (Transcript, Output (Git, [A ("log"), A ("--format=%H %T %P %s%n%b")]));
            Append (Transcript, Output (Tool, [A ("subtree"), A ("split"), A ("--prefix=v/lib")]));
            Append (Transcript, Output (Git, [1 => A ("show-ref")]));
         when Merge_Tree =>
            Init (Root);
            declare
               Mid : constant String := LF & "b" & LF & "c" & LF & "d" & LF & "e" & LF & "f" & LF;
               Index : Unbounded_String;
               procedure Remember (Item : D.Directory_Entry_Type) is
               begin
                  if Length (Index) = 0 or else D.Full_Name (Item) < To_String (Index) then
                     Index := A (D.Full_Name (Item));
                  end if;
               end Remember;
               function Count (Dir : String) return Natural is
                  N : Natural := 0;
                  procedure Visit (Item : D.Directory_Entry_Type) is
                     use type D.File_Kind;
                  begin
                     if D.Simple_Name (Item) in "." | ".."
                       or else Ada.Strings.Fixed.Index (D.Simple_Name (Item), "pack") > 0
                     then
                        return;
                     elsif D.Kind (Item) = D.Directory then
                        N := N + Count (D.Full_Name (Item));
                     elsif D.Kind (Item) = D.Ordinary_File then
                        N := N + 1;
                     end if;
                  end Visit;
               begin
                  D.Search (Dir, "*", [others => True], Visit'Access);
                  return N;
               end Count;
            begin
               F.Write_Raw_File ("g", "x" & LF);
               F.Write_Raw_File ("f", "a" & Mid & "g" & LF);
               Save_All ("base");
               Switch ("feat", True);
               F.Write_Raw_File ("f", "A" & Mid & "g" & LF);
               F.Write_Raw_File ("h", "n" & LF);
               Save_All ("feat");
               Switch ("main");
               Commit ("main", "a" & Mid & "G" & LF);
               Compare ([A ("merge-tree"), A ("--write-tree"), A ("feat"), A ("main")]);
               Switch ("conf", True);
               Commit ("conf", "ZZZ" & Mid & "g" & LF);
               declare
                  Result : constant P.Captured_Process := Execute
                    (Tool, [A ("merge-tree"), A ("--write-tree"), A ("feat"), A ("conf")]);
                  Tree : constant String := First_Line (To_String (Result.Output));
               begin
                  Append (Transcript, Result.Output);
                  Record_Line (Number (Result.Status));
                  Append (Transcript, Output (Git, [A ("cat-file"), A ("-p"), A (Tree & ":f")]));
               end;
               Compare ([A ("merge-tree"), A ("--write-tree"), A ("--name-only"), A ("feat"), A ("conf")]);
               Setup ([A ("gc"), A ("-q")]);
               D.Search (".git/objects/pack", "*.idx", [D.Ordinary_File => True, others => False], Remember'Access);
               Append (Transcript, Output (Tool, [1 => A ("show-index")], F.Read_Raw_File (To_String (Index))));
               declare
                  Id : constant String := First_Line (Output (Git, [A ("rev-parse"), A ("HEAD:f")]));
                  Path : constant String := First_Line (Output (Tool, [A ("unpack-file"), A (Id)]));
               begin
                  if Path /= D.Simple_Name (Path) then
                     raise Program_Error with "unexpected unpack-file path";
                  end if;
                  Append (Transcript, F.Read_Raw_File (Path));
                  D.Delete_File (Path);
               end;
               Append (Transcript, Output (Git, [A ("hash-object"), A ("-w"), A ("--stdin")], "loose" & LF));
               Record_Line (Number (Count (".git/objects")));
               Compare ([1 => A ("prune-packed")]);
               Record_Line (Number (Count (".git/objects")));
            end;
         when Merge_Index =>
            Init (Root);
            declare
               One : constant String := (if Reference then "git-merge-one-file" else "version-merge-one-file");
               Mid : constant String := LF & "b" & LF & "c" & LF & "d" & LF;
               function Ancestor (Left, Right : String) return String is
                 (First_Line (Output (Git, [A ("merge-base"), A (Left), A (Right)])));
               procedure Clean is
               begin
                  Setup ([A ("reset"), A ("-q"), A ("--hard")]);
                  Setup ([A ("clean"), A ("-qfd")]);
               end Clean;
               procedure Merge_One is
                  Result : constant P.Captured_Process := Execute (Tool, [A ("merge-index"), A (One), A ("-a")]);
               begin
                  Append (Transcript, Result.Output);
                  Record_Line (Number (Result.Status));
               end Merge_One;
               procedure Conflicted_File is
                  Text : constant String := F.Read_Raw_File ("f");
                  Prefix : constant String := ".merge_file_";
                  I : Positive := Text'First;
               begin
                  while I <= Text'Last loop
                     if I + Prefix'Length <= Text'Last and then Text (I .. I + Prefix'Length - 1) = Prefix then
                        Append (Transcript, "LABEL");
                        I := I + Prefix'Length;
                        while I <= Text'Last and then Text (I) in '0' .. '9' | 'A' .. 'Z' | 'a' .. 'z' loop
                           I := I + 1;
                        end loop;
                     else
                        Append (Transcript, Text (I));
                        I := I + 1;
                     end if;
                  end loop;
               end Conflicted_File;
            begin
               F.Write_Raw_File ("k", "k" & LF);
               F.Write_Raw_File ("f", "a" & Mid & "e" & LF);
               Save_All ("base");
               Switch ("feat", True);
               F.Write_Raw_File ("n", "n" & LF);
               F.Write_Raw_File ("f", "A" & Mid & "e" & LF);
               Save_All ("feat");
               Switch ("main");
               D.Delete_File ("k");
               F.Write_Raw_File ("f", "a" & Mid & "E" & LF);
               Save_All ("main");
               declare
                  B : constant Unbounded_String := A (Ancestor ("main", "feat"));
               begin
                  Setup ([A ("read-tree"), A ("-m"), B, A ("HEAD"), A ("feat")]);
                  Merge_One;
                  Append (Transcript, Output (Git, [A ("ls-files"), A ("-s")]));
                  Append (Transcript, F.Read_Raw_File ("f"));
                  Append (Transcript, Output (P.Locate_Command ("ls"), [1 => A (".")]));
                  Clean;
                  Switch ("c1", True);
                  Commit ("c1", "a" & LF & "XXX" & LF & "c" & LF & "d" & LF & "e" & LF);
                  Setup ([A ("checkout"), A ("-q"), A ("-b"), A ("c2"), A ("feat")]);
                  Commit ("c2", "a" & LF & "YYY" & LF & "c" & LF & "d" & LF & "e" & LF);
                  Switch ("c1");
                  declare
                     B2 : constant Unbounded_String := A (Ancestor ("c1", "c2"));
                  begin
                     Setup ([A ("read-tree"), A ("-m"), B2, A ("c1"), A ("c2")]);
                     Merge_One;
                     Conflicted_File;
                     Append (Transcript, Output (Git, [A ("ls-files"), A ("-s"), A ("f")]));
                     Clean;
                     Compare ([A ("merge-ours"), B2, A ("--"), A ("HEAD"), A ("c2")]);
                     Compare ([A ("merge-recursive"), B2, A ("--"), A ("HEAD"), A ("c2")]);
                     Append (Transcript, Output (Git, [A ("ls-files"), A ("-s"), A ("f")]));
                     Clean;
                  end;
                  Switch ("main");
                  Compare ([A ("merge-resolve"), B, A ("--"), A ("HEAD"), A ("feat")]);
                  Append (Transcript, F.Read_Raw_File ("f"));
                  Clean;
                  Compare ([A ("merge-octopus"), B, A ("--"), A ("HEAD"), A ("feat")]);
               end;
            end;
         when History =>
            Init (Root);
            F.Write_Raw_File ("f", "base" & LF);
            F.Write_Raw_File ("secret.txt", "s" & LF);
            Save_All ("base");
            for C in Character range 'x' .. 'z' loop
               declare
                  Name : constant String := [C];
               begin
                  Setup ([A ("checkout"), A ("-q"), A ("-b"), A (Name), A ("main")]);
                  F.Write_Raw_File (Name & ".txt", Name & LF);
                  Save_All (Name);
               end;
            end loop;
            Switch ("main");
            F.Write_Raw_File ("m.txt", "main2" & LF);
            Save_All ("main2");
            Setup ([A ("merge"), A ("-q"), A ("--no-ff"), A ("-m"), A ("octopus"), A ("x"), A ("y"), A ("z")]);
            Compare ([A ("commit-graph"), A ("write"), A ("--reachable")]);
            Record_Line (GNAT.SHA1.Digest (F.Read_Raw_File (".git/objects/info/commit-graph")));
            Append (Transcript, Output (Git, [A ("commit-graph"), A ("verify")]));
            declare
               Data : constant String := Output (Tool, [A ("fast-export"), A ("--all")]);
            begin
               Init (Root & "/rt");
               Append (Transcript, Output (Git, [A ("fast-import"), A ("--quiet")], Data));
               Append (Transcript, Output (P.Locate_Command ("sort"), [],
                       Output (Git, [A ("log"), A ("--all"), A ("--format=%H %T %P %s")])));
               D.Set_Directory (Root);
            end;
            declare
               procedure Filter (Kind, Program : String) is
                  Result : constant P.Captured_Process :=
                    Execute (Tool, [A ("filter-branch"), A ("-f"), A (Kind), A (Program), A ("HEAD")]);
               begin
                  Record_Line ("filter rc=" & Number (Result.Status));
                  Select_Lines (To_String (Result.Output), "Rewrite", False);
               end Filter;
            begin
               Fixture_Programs.Install (Base & "/change-message", Fixture_Programs.Change_Message);
               Filter ("--index-filter", "git rm -q --cached --ignore-unmatch secret.txt");
               Append (Transcript, Output (Git, [A ("log"), A ("--format=%H %T %s")]));
               Append (Transcript, Output (Git, [A ("ls-tree"), A ("-r"), A ("HEAD"), A ("--name-only")]));
               Select_Lines (Output (Git, [1 => A ("show-ref")]), "original");
               Filter ("--msg-filter", P.Shell_Quote (Base & "/change-message"));
               Append (Transcript, Output (Git, [A ("log"), A ("--format=%s")]));
            end;
         when Rerere =>
            Conflict ("merge");
         when Merge_Conflict =>
            Conflict ("merge");
            Conflict ("diff3");
            Conflict ("zdiff3");
            Conflict ("ours");
            Conflict ("crlf");
         when Bisect =>
            Init (Root);
            for I in 1 .. 7 loop
               Commit ("commit " & Number (I),
                       (if I = 1 then "" else F.Read_Raw_File ("f")) & "l" & Number (I) & LF);
            end loop;
            Compare ([A ("bisect"), A ("start")]);
            Compare ([A ("bisect"), A ("bad")]);
            Compare ([A ("bisect"), A ("good"), A ("HEAD~6")]);
            Compare ([A ("bisect"), A ("good")]);
            Compare ([A ("bisect"), A ("bad")]);
            Compare ([A ("bisect"), A ("bad")]);
            Compare ([A ("bisect"), A ("log")]);
            Compare ([A ("bisect"), A ("terms")]);
            Compare ([A ("bisect"), A ("reset")]);
            Compare ([A ("bisect"), A ("start"), A ("--term-old"), A ("old"), A ("--term-new"), A ("new"),
                      A ("HEAD"), A ("HEAD~6")]);
            Compare ([A ("bisect"), A ("terms")]);
            Compare ([A ("bisect"), A ("log")]);
            Compare ([A ("bisect"), A ("reset")]);
         when Show_Branch =>
            Init (Root);
            Commit ("b1");
            Commit ("b2");
            Setup ([A ("branch"), A ("feature")]);
            Setup ([A ("branch"), A ("topic")]);
            Commit ("m3");
            Setup ([A ("checkout"), A ("-q"), A ("feature")]);
            Commit ("f3");
            Commit ("f4");
            Commit ("f5");
            Setup ([A ("checkout"), A ("-q"), A ("topic")]);
            Commit ("t3");
            Setup ([A ("checkout"), A ("-q"), A ("main")]);
            Compare ([A ("show-branch"), A ("main"), A ("feature"), A ("topic")]);
            Compare ([A ("show-branch"), A ("topic"), A ("feature"), A ("main")]);
            Compare ([A ("show-branch"), A ("feature"), A ("main")]);
            Compare ([A ("show-branch"), A ("main")]);
            Compare ([1 => A ("show-branch")]);
            Compare ([A ("show-branch"), A ("--list")]);
            Compare ([A ("show-branch"), A ("--list"), A ("main"), A ("feature")]);
      end case;
      D.Set_Directory (Start);
      return To_String (Transcript);
   exception
      when others =>
         D.Set_Directory (Start);
         raise;
   end Run;
end Native_Comparisons;
