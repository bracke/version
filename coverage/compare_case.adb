with GNAT.Regpat;
with Ada.Directories;
with GNAT.OS_Lib;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Hostkit.Process;
with Project_Tools.Files;
with Project_Tools.Processes;
with Parity_Commands; use Parity_Commands;

function Compare_Case
  (Program, Line, Path : String; Validate_Only : Boolean := False) return Integer
is
   package P renames Project_Tools.Processes;
   package F renames Project_Tools.Files;
   package D renames Ada.Directories;
   package S renames Ada.Strings.Fixed;
   LF : constant Character := ASCII.LF;
   type Check is
     (Normal,
      Cat_Git_Creds,
      Cat_Git_Config,
      Ls_Out,
      Quiet_Cat_Out_0002,
      Ls_Out2,
      Ls_Out3,
      Ls_Out4,
      Ls_Out5,
      Ls_Out6,
      Ls_Out7,
      Ls_Out8,
      Ls_Out9,
      Inspect_Commit,
      Sort_Marks_Out,
      Git_Log_Oneline_All,
      Imported_Refs,
      Git_Ls_Tree_R_Refs_Heads_Imported,
      Git_Cat_File_Commit_Refs_Heads_Imported,
      Git_Cat_File_Tag_Refs_Tags_Imported_Tag,
      Git_Log_Oneline_Refs_Heads_Ontop,
      Git_Ls_Tree_R_Name_Only_Refs_Heads_Ontop,
      Sort_Im_Out,
      Git_Rev_Parse_Verify_Q_Refs_Heads_Imported,
      Git_Fast_Export_Refs_Heads_Imported,
      Git_Log_Oneline,
      Git_Log_Format_H_An_Ae_At_Cn_Ce_S,
      Git_Log_Format_S_1,
      Git_Log_Format_B_1,
      Git_Log_Format_At_Ct_1,
      Always_Git_Status_Short,
      Git_Log_Oneline_Git_Status_Short,
      Always_Git_Log_Oneline,
      Quiet,
      Count_Loose_Objects,
      Git_Ls_Files_S,
      Git_Ls_Files_S_Cat_Hello_Txt,
      Cat_Hello_Txt,
      Git_Ls_Files_V,
      Find_Out_Type_F_Sort,
      Cat_Out_Hello_Txt_Out_Sub_Nested_Txt,
      Check_Executable,
      Check_Symlink,
      Read_Unpacked,
      Find_Git_Objects_Type_F_Sort,
      Git_Count_Objects_V,
      Git_Branch,
      Git_Rev_Parse_Newbr,
      Git_Rev_Parse_Main,
      Git_Branch_R,
      Git_Branch_V,
      Git_Branch_Vv,
      Git_Symbolic_Ref_HEAD,
      Git_Show_Ref_Origin_HEAD,
      Git_Rev_Parse_Verify_HEAD,
      Git_Show_Ref_Refs_Heads_Newref,
      Git_Rev_Parse_Newref,
      Git_Show_Ref,
      Git_Reflog_Show_Main,
      Git_Show_Ref_Refs_Remotes_Origin_HEAD,
      Git_Show_Ref_Refs_Remotes_Origin_Main,
      Git_Show_Ref_Refs_Heads_Main,
      Git_For_Each_Ref,
      Git_Branch_A,
      Cat_Git_Packed_Refs,
      Delete_Branch,
      Move_Main,
      Git_Show_Ref_Refs_Custom_Odd,
      Refresh_Status,
      Ls_Git_Refs_Remotes,
      Ls_Git_Refs_Remotes_Origin,
      Cat_Git_Refs_Remotes_Origin_Main,
      Cat_Git_Refs_Tags_V1,
      Ls_Git_Refs_Heads,
      Cat_Git_Refs_Heads_Newb,
      Cat_Git_FETCH_HEAD,
      Ls_Git_Refs_Tags,
      Cat_F_Txt,
      Ls_Git_Origin_Git_Refs_Heads,
      Cat_Git_Origin_Git_Refs_Heads_Main,
      Ls_Git_Origin_Git_Refs_Tags,
      Ls_A_C,
      Cat_C_Git_HEAD,
      Cat_C_Git_Config,
      Ls_C_Git_Refs_Remotes_Origin,
      Ls_C_Git,
      Cat_M_Git_Config,
      Bundle_Header,
      Cat_Sub_Git_HEAD,
      Cat_Bare_Git_HEAD,
      Ls_Sub_Git,
      Rebase_Main,
      Rebase_Dates,
      Rebase_Dirty,
      Rebase_Conflict,
      Rebase_State,
      Rebase_Resolve,
      Rebase_Unresolved,
      Rebase_Skip,
      Rebase_Abort,
      Rebase_Duplicate,
      Rebase_Empty,
      Rebase_Keep_Empty,
      Rebase_Onto,
      Rebase_Root,
      Rebase_Interactive,
      Rebase_Squash,
      Rebase_Edit,
      Rebase_Drop,
      Rebase_Autosquash,
      Rebase_Merges,
      Sparse_Dirty,
      Sparse_Init,
      Sparse_Set,
      Sparse_Add,
      Sparse_Set_Input,
      Sparse_Add_Input,
      Sparse_Reapply,
      Sparse_Disable,
      Sparse_No_Cone,
      Notes_Remove,
      Notes_Copy,
      Notes_Reuse,
      Notes_Edit,
      Notes_Extra,
      Notes_First,
      Notes_File,
      Notes_Empty,
      Notes_Invalid,
      Notes_Append);
   function Field (N : Positive) return String is
      Start : Positive := Line'First;
      Stop : Natural;
   begin
      for I in 1 .. N loop
         Stop := S.Index (Line (Start .. Line'Last), " :: ");
         if Stop = 0 then
            return (if I = N then Line (Start .. Line'Last) else "");
         elsif I = N then
            return Line (Start .. Stop - 1);
         end if;
         Start := Stop + 4;
      end loop;
      raise Program_Error;
   end Field;

   Kind : constant Check := (if Field (3) = "" then Normal else Check'Value (Field (3)));
   Log, Errors, Last : Text;
   Code : Integer := 0;
   Input_File : constant String := Path & ".stdin";
   Output_File : constant String := Path & ".stdout";
   Error_File : constant String := Path & ".stderr";

   --  Preserve binary output and final newlines. Ignore only the same volatile
   --  fields in both transcripts.
   function Normalized (Data : String) return String is
      use GNAT.Regpat;
      Time : constant Pattern_Matcher :=
        Compile ("\(Not Committed Yet [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} [+-][0-9]{4}");
      Rewrite : constant Pattern_Matcher := Compile ("Rewrite [0-9a-f]{7,40} \([0-9]+/[0-9]+\)");
      Stamp : constant Pattern_Matcher := Compile ("\.[0-9]{9,}\.git\.");
      Result : Text;
      First : Positive := Data'First;

      procedure Replace (Value : in out Text; Pattern : Pattern_Matcher; By : String) is
         Matches : Match_Array (0 .. 0);
         Start : Positive := 1;
      begin
         loop
            Match (Pattern, Str (Value), Matches, Data_First => Start);
            exit when Matches (0) = No_Match;
            Replace_Slice (Value, Matches (0).First, Matches (0).Last, By);
            Start := Matches (0).First + By'Length;
         end loop;
      end Replace;
   begin
      for I in Data'First .. Data'Last + 1 loop
         if I > Data'Last or else Data (I) = LF then
            declare
               Value : Text := U (Data (First .. I - 1));
               Pos : Natural;
            begin
               loop
                  Pos := Index (Value, Path);
                  exit when Pos = 0;
                  Replace_Slice (Value, Pos, Pos + Path'Length - 1, "<REPO>");
               end loop;
               if Index (Value, "(Not Committed Yet ") /= 0 then
                  Replace (Value, Time, "(Not Committed Yet <NOW>");
               end if;
               if Index (Value, "Rewrite ") /= 0 and then Match (Rewrite, Str (Value)) then
                  Value := U ("<REWRITE-PROGRESS>");
               end if;
               if Index (Value, ".git.") /= 0 then
                  Replace (Value, Stamp, ".<TS>.git.");
               end if;
               Append (Result, Value);
               if I <= Data'Last then
                  Append (Result, LF);
               end if;
               First := I + 1;
            end;
         end if;
      end loop;
      return Str (Result);
   end Normalized;

   function Pack_Path (Extension : String) return String is
      Search : D.Search_Type;
      Item : D.Directory_Entry_Type;
      Result : Text;
   begin
      D.Start_Search (Search, ".git/objects/pack", "*." & Extension);
      while D.More_Entries (Search) loop
         D.Get_Next_Entry (Search, Item);
         if Length (Result) /= 0 then
            D.End_Search (Search);
            raise Program_Error with "expected a single pack";
         end if;
         Result := U (".git/objects/pack/" & D.Simple_Name (Item));
      end loop;
      D.End_Search (Search);
      if Length (Result) = 0 then
         raise Program_Error with "missing pack";
      end if;
      return Str (Result);
   end Pack_Path;

   function Read_Input (Name : String) return String is
   begin
      if Name in "-" | "" | "/dev/null" then
         return "";
      elsif Name = ".git/objects/pack/*.pack" then
         return F.Read_Raw_File (Pack_Path ("pack"));
      elsif S.Index (Name, "text:") = Name'First then
         declare
            Result : Text;
            I : Positive := Name'First + 5;
         begin
            while I <= Name'Last loop
               if I < Name'Last and then Name (I .. I + 1) = "\n" then
                  Append (Result, LF);
                  I := I + 2;
               else
                  Append (Result, Name (I));
                  I := I + 1;
               end if;
            end loop;
            return Str (Result);
         end;
      end if;
      return F.Read_Raw_File (Name);
   end Read_Input;

   function Query (Args : String; Input : String := "") return String;

   procedure Launch
     (Name, Args : String; Input : String := ""; Silent : Boolean := False;
      Capture : Boolean := False; Settings : String := "")
   is
      Words : Hostkit.String_Vectors.Vector;
      Actual : constant String :=
        (if Settings /= "" then P.Locate_Command ("env")
         elsif GNAT.OS_Lib.Is_Absolute_Path (Name) then Name else P.Locate_Command (Name));
      Result : Hostkit.Process.Process_Outcome;
   begin
      if Settings /= "" then
         for Arg of P.Split_Arguments (Settings) loop
            Words.Append (Arg);
         end loop;
         Words.Append (U (Name));
      end if;
      for Arg of P.Split_Arguments (Args) loop
         declare
            Word : constant String := Str (Arg);
         begin
            if S.Index (Word, "@oid:") = 1 then
               Words.Append (U (Query ("rev-parse " & Word (6 .. Word'Last))));
            elsif Word = "@change-message" then
               Words.Append (U (P.Shell_Quote (D.Full_Name (".git/change-message"))));
            elsif S.Index (Word, "@pack:") = 1 then
               Words.Append (U (Pack_Path (Word (7 .. Word'Last))));
            else
               Words.Append (Arg);
            end if;
         end;
      end loop;
      F.Write_Raw_File (Input_File, Input);
      Result := Hostkit.Process.Run_Captured
        (Actual, Words, Stdin_Path => Input_File, Stdout_Path => Output_File,
         Stderr_Path => Error_File, Timeout_Ms => 30_000);
      if not Result.Started or else Result.Timed_Out then
         raise Program_Error with "cannot complete " & Name & " " & Args;
      end if;
      Code := Result.Exit_Status;
      Last := U (F.Read_Raw_File (Output_File));
      if not Silent then
         Append (Errors, F.Read_Raw_File (Error_File));
         if not Capture then
            Append (Log, Last);
         end if;
      end if;
   end Launch;

   function Query (Args : String; Input : String := "") return String is
   begin
      Launch ("git", Args, Input, Capture => True);
      if Code /= 0 then
         raise Program_Error with "git failed: " & Args;
      end if;
      while Length (Last) > 0 and then Element (Last, Length (Last)) = LF loop
         Delete (Last, Length (Last), Length (Last));
      end loop;
      return Str (Last);
   end Query;

   procedure Tool
     (Args : String; Input : String := ""; Silent : Boolean := False;
      Capture : Boolean := False; Settings : String := "") is
   begin
      Launch (Program, Args, Input, Silent, Capture, Settings);
   end Tool;

   procedure Report_Status is
   begin
      Append (Log, "rc=" & Img (Code) & LF);
      Code := 0;
   end Report_Status;

   procedure Count_Output (Bytes : Boolean := False) is
   begin
      Append (Log, Img (if Bytes then Length (Last) else Count (Last, [LF])) & LF);
      Code := 0;
   end Count_Output;

   procedure Sort_Output is
   begin
      Launch ("sort", "", Str (Last));
   end Sort_Output;

   procedure Observe is
   begin
      case Kind is
         when Cat_Git_Creds =>
            Launch ("cat", ".git/creds");
         when Cat_Git_Config =>
            Launch ("cat", ".git/config");
         when Ls_Out =>
            Launch ("ls", "out");
         when Quiet_Cat_Out_0002 =>
            Launch ("cat", "out/0002");
         when Ls_Out2 =>
            Launch ("ls", "out2");
         when Ls_Out3 =>
            Launch ("ls", "out3");
         when Ls_Out4 =>
            Launch ("ls", "out4");
         when Ls_Out5 =>
            Launch ("ls", "out5");
         when Ls_Out6 =>
            Launch ("ls", "out6");
         when Ls_Out7 =>
            Launch ("ls", "out7");
         when Ls_Out8 =>
            Launch ("ls", "out8");
         when Ls_Out9 =>
            Launch ("ls", "out9");
         when Inspect_Commit =>
            Launch ("git", "cat-file commit " & Query ("commit-tree HEAD^{tree} -p HEAD -m msg"));
         when Sort_Marks_Out =>
            Launch ("sort", "marks.out");
         when Git_Log_Oneline_All =>
            Launch ("git", "log --oneline --all");
         when Imported_Refs =>
            Launch ("git", "rev-parse refs/heads/imported refs/heads/imported-alias refs/tags/imported-tag");
         when Git_Ls_Tree_R_Refs_Heads_Imported =>
            Launch ("git", "ls-tree -r refs/heads/imported");
         when Git_Cat_File_Commit_Refs_Heads_Imported =>
            Launch ("git", "cat-file commit refs/heads/imported");
         when Git_Cat_File_Tag_Refs_Tags_Imported_Tag =>
            Launch ("git", "cat-file tag refs/tags/imported-tag");
         when Git_Log_Oneline_Refs_Heads_Ontop =>
            Launch ("git", "log --oneline refs/heads/ontop");
         when Git_Ls_Tree_R_Name_Only_Refs_Heads_Ontop =>
            Launch ("git", "ls-tree -r --name-only refs/heads/ontop");
         when Sort_Im_Out =>
            Launch ("sort", "im.out");
         when Git_Rev_Parse_Verify_Q_Refs_Heads_Imported =>
            Launch ("git", "rev-parse --verify -q refs/heads/imported");
         when Git_Fast_Export_Refs_Heads_Imported =>
            Launch ("git", "fast-export refs/heads/imported");
         when Git_Log_Oneline =>
            Launch ("git", "log --oneline");
         when Git_Log_Format_H_An_Ae_At_Cn_Ce_S =>
            Launch ("git", "log --format='%H %an %ae %at %cn %ce %s'");
         when Git_Log_Format_S_1 =>
            Launch ("git", "log --format=%s -1");
         when Git_Log_Format_B_1 =>
            Launch ("git", "log --format=%B -1");
         when Git_Log_Format_At_Ct_1 =>
            Launch ("git", "log --format='%at %ct' -1");
         when Always_Git_Status_Short =>
            Launch ("git", "status --short");
         when Git_Log_Oneline_Git_Status_Short =>
            Launch ("git", "log --oneline");
            if Code = 0 then
               Launch ("git", "status --short");
            end if;
         when Always_Git_Log_Oneline =>
            Launch ("git", "log --oneline");
         when Count_Loose_Objects =>
            Launch ("find", ".git/objects -type f -name '*' -not -path '*pack*'", Capture => True);
            Count_Output;
         when Git_Ls_Files_S =>
            Launch ("git", "ls-files -s");
         when Git_Ls_Files_S_Cat_Hello_Txt =>
            Launch ("git", "ls-files -s");
            if Code = 0 then
               Launch ("cat", "hello.txt");
            end if;
         when Cat_Hello_Txt =>
            Launch ("cat", "hello.txt");
         when Git_Ls_Files_V =>
            Launch ("git", "ls-files -v");
         when Find_Out_Type_F_Sort =>
            Launch ("find", "out -type f", Capture => True);
            Sort_Output;
         when Cat_Out_Hello_Txt_Out_Sub_Nested_Txt =>
            Launch ("cat", "out/hello.txt out/sub/nested.txt");
         when Check_Executable =>
            Launch ("test", "-x out/run.dat");
            if Code = 0 then
               Append (Log, "exec-bit-kept" & LF);
            end if;
         when Check_Symlink =>
            Launch ("test", "-L out/link.txt");
            if Code = 0 then
               Append (Log, "symlink-kept" & LF);
            end if;
         when Read_Unpacked =>
            Launch ("xargs", "cat", Str (Last));
         when Find_Git_Objects_Type_F_Sort =>
            Launch ("find", ".git/objects -type f", Capture => True);
            Sort_Output;
         when Git_Count_Objects_V =>
            Launch ("git", "count-objects -v");
         when Git_Branch =>
            Launch ("git", "branch");
         when Git_Rev_Parse_Newbr =>
            Launch ("git", "rev-parse newbr");
         when Git_Rev_Parse_Main =>
            Launch ("git", "rev-parse main");
         when Git_Branch_R =>
            Launch ("git", "branch -r");
         when Git_Branch_V =>
            Launch ("git", "branch -v");
         when Git_Branch_Vv =>
            Launch ("git", "branch -vv");
         when Git_Symbolic_Ref_HEAD =>
            Launch ("git", "symbolic-ref HEAD");
         when Git_Show_Ref_Origin_HEAD =>
            Launch ("git", "show-ref origin/HEAD");
         when Git_Rev_Parse_Verify_HEAD =>
            Launch ("git", "rev-parse --verify HEAD");
         when Git_Show_Ref_Refs_Heads_Newref =>
            Launch ("git", "show-ref refs/heads/newref");
         when Git_Rev_Parse_Newref =>
            Launch ("git", "rev-parse newref");
         when Git_Show_Ref =>
            Launch ("git", "show-ref");
         when Git_Reflog_Show_Main =>
            Launch ("git", "reflog show main");
         when Git_Show_Ref_Refs_Remotes_Origin_HEAD =>
            Launch ("git", "show-ref refs/remotes/origin/HEAD");
         when Git_Show_Ref_Refs_Remotes_Origin_Main =>
            Launch ("git", "show-ref refs/remotes/origin/main");
         when Git_Show_Ref_Refs_Heads_Main =>
            Launch ("git", "show-ref refs/heads/main");
         when Git_For_Each_Ref =>
            Launch ("git", "for-each-ref");
         when Git_Branch_A =>
            Launch ("git", "branch -a");
         when Cat_Git_Packed_Refs =>
            Launch ("cat", ".git/packed-refs");
         when Delete_Branch =>
            Launch ("git", "branch -d merged-br");
            if Code = 0 then
               Launch ("git", "show-ref");
            end if;
         when Move_Main =>
            Launch ("git", "update-ref refs/heads/main " & Query ("rev-parse topic"));
            if Code = 0 then
               Launch ("git", "show-ref refs/heads/main");
            end if;
         when Git_Show_Ref_Refs_Custom_Odd =>
            Launch ("git", "show-ref refs/custom/odd");
         when Refresh_Status =>
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
         when Ls_Git_Refs_Remotes =>
            Launch ("ls", ".git/refs/remotes");
         when Ls_Git_Refs_Remotes_Origin =>
            Launch ("ls", ".git/refs/remotes/origin");
         when Cat_Git_Refs_Remotes_Origin_Main =>
            Launch ("cat", ".git/refs/remotes/origin/main");
         when Cat_Git_Refs_Tags_V1 =>
            Launch ("cat", ".git/refs/tags/v1");
         when Ls_Git_Refs_Heads =>
            Launch ("ls", ".git/refs/heads");
         when Cat_Git_Refs_Heads_Newb =>
            Launch ("cat", ".git/refs/heads/newb");
         when Cat_Git_FETCH_HEAD =>
            Launch ("cat", ".git/FETCH_HEAD");
         when Ls_Git_Refs_Tags =>
            Launch ("ls", ".git/refs/tags");
         when Cat_F_Txt =>
            Launch ("cat", "f.txt");
         when Ls_Git_Origin_Git_Refs_Heads =>
            Launch ("ls", ".git/origin.git/refs/heads");
         when Cat_Git_Origin_Git_Refs_Heads_Main =>
            Launch ("cat", ".git/origin.git/refs/heads/main");
         when Ls_Git_Origin_Git_Refs_Tags =>
            Launch ("ls", ".git/origin.git/refs/tags");
         when Ls_A_C =>
            Launch ("ls", "-a c");
         when Cat_C_Git_HEAD =>
            Launch ("cat", "c/.git/HEAD");
         when Cat_C_Git_Config =>
            Launch ("cat", "c/.git/config");
         when Ls_C_Git_Refs_Remotes_Origin =>
            Launch ("ls", "c/.git/refs/remotes/origin");
         when Ls_C_Git =>
            Launch ("ls", "c.git");
         when Cat_M_Git_Config =>
            Launch ("cat", "m.git/config");
         when Bundle_Header =>
            declare
               Data : constant String := F.Read_Raw_File ("b.bundle");
               Stop : constant Natural := S.Index (Data, LF & LF);
            begin
               Append (Log, Data (1 .. (if Stop = 0 then Data'Last else Stop + 1)));
            end;
         when Cat_Sub_Git_HEAD =>
            Launch ("cat", "sub/.git/HEAD");
         when Cat_Bare_Git_HEAD =>
            Launch ("cat", "bare.git/HEAD");
         when Ls_Sub_Git =>
            Launch ("ls", "sub/.git");
         when others => null;
      end case;
   end Observe;

   procedure Scenario is
   begin
      case Kind is
         when Rebase_Main =>
            Tool ("rebase main", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
         when Rebase_Dates =>
            Tool ("rebase main", Silent => True);
            Launch ("git", "log --format='%s|%ad|%cd' --date=raw");
         when Rebase_Dirty =>
            F.Write_Raw_File ("junk.txt", "junk" & LF);
            Tool ("rebase main", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
         when Rebase_Conflict =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            Report_Status;
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
            Launch ("cat", "a.txt");
         when Rebase_State =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            Launch ("ls", ".git", Capture => True);
            Launch ("grep", "rebase", Str (Last));
         when Rebase_Resolve =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            F.Write_Raw_File ("a.txt", "1" & LF & "M" & LF & "X" & LF);
            Launch ("git", "add a.txt");
            Tool ("rebase --continue", Silent => True, Settings => "GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --oneline");
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
         when Rebase_Unresolved =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            Tool ("rebase --continue", Silent => True, Settings => "GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
         when Rebase_Skip =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            Tool ("rebase --skip", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
            Launch ("cat", "a.txt");
         when Rebase_Abort =>
            Launch ("git", "checkout -q clash");
            Tool ("rebase main", Silent => True);
            Tool ("rebase --abort", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
            Launch ("cat", "a.txt");
         when Rebase_Duplicate =>
            Launch ("git", "checkout -q dup");
            Tool ("rebase main", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
         when Rebase_Empty =>
            Launch ("git", "checkout -q empties");
            Tool ("rebase main", Silent => True);
            Report_Status;
            Launch ("git", "log --format=%s");
         when Rebase_Keep_Empty =>
            Launch ("git", "checkout -q empties");
            Tool ("rebase --keep-empty main", Silent => True);
            Report_Status;
            Launch ("git", "log --format=%s");
         when Rebase_Onto =>
            Tool ("rebase --onto main base feature", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline feature");
         when Rebase_Root =>
            Tool ("rebase --root --onto main", Silent => True);
            Report_Status;
            Launch ("git", "log --oneline");
         when Rebase_Interactive =>
            Tool ("rebase -i main", Silent => True, Settings => "GIT_SEQUENCE_EDITOR=.git/keep GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --oneline");
         when Rebase_Squash =>
            Launch ("git", "checkout -q squashy");
            Tool ("rebase -i main", Silent => True, Settings => "GIT_SEQUENCE_EDITOR=.git/sq GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --format=%s");
         when Rebase_Edit =>
            Tool ("rebase -i main", Silent => True, Settings => "GIT_SEQUENCE_EDITOR=.git/ed GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --oneline");
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
         when Rebase_Drop =>
            Launch ("git", "checkout -q squashy");
            Tool ("rebase -i main", Silent => True, Settings => "GIT_SEQUENCE_EDITOR=.git/drop GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --format=%s");
         when Rebase_Autosquash =>
            Launch ("git", "checkout -q squashy");
            Tool ("rebase -i --autosquash main",
                  Silent => True, Settings => "GIT_SEQUENCE_EDITOR=true GIT_EDITOR=true");
            Report_Status;
            Launch ("git", "log --format=%s");
         when Rebase_Merges =>
            Tool ("rebase --rebase-merges main", Silent => True, Settings => "GIT_SEQUENCE_EDITOR=true");
            Report_Status;
            Launch ("git", "log --oneline");
         when Sparse_Dirty =>
            Tool ("sparse-checkout set src", Silent => True);
            Report_Status;
            Launch ("git", "update-index -q --refresh");
            Launch ("git", "status --porcelain");
         when Sparse_Init =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout init", Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Set =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set src", Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Add =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set src", Silent => True);
            Tool ("sparse-checkout add docs", Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Set_Input =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set --stdin", Input => "src" & LF, Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Add_Input =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set src", Silent => True);
            Tool ("sparse-checkout add --stdin", Input => "docs" & LF, Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Reapply =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set src", Silent => True);
            Launch ("git", "checkout -q main -- tools");
            Tool ("sparse-checkout reapply", Silent => True);
            Report_Status;
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_Disable =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set src", Silent => True);
            Tool ("sparse-checkout disable", Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Sparse_No_Cone =>
            Launch ("git", "checkout -q -- .");
            Launch ("rm", "-f notes.txt");
            Tool ("sparse-checkout set --no-cone '/*' '!/docs/'", Silent => True);
            Report_Status;
            Tool ("sparse-checkout list");
            Launch ("find", ". -path ./.git -prune -o -type f -print", Capture => True);
            Sort_Output;
         when Notes_Remove =>
            Launch ("git", "notes add -f -m z HEAD", Silent => True);
            Launch ("git", "notes add -f -m z2 HEAD~1", Silent => True);
            Tool ("notes remove --stdin", Input => Query ("rev-parse HEAD HEAD~1") & LF, Silent => True);
            Report_Status;
            Tool ("notes list");
         when Notes_Copy =>
            Tool ("notes add -C " & Query ("hash-object -w --stdin", "reused") & " HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_Reuse =>
            Tool ("notes add --reuse-message=" & Query ("hash-object -w --stdin", "reused") & " HEAD~1",
                  Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_Edit =>
            Tool ("notes add -c " & Query ("hash-object -w --stdin", "reused") & " HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_Extra =>
            Tool ("notes add -C " & Query ("hash-object -w --stdin", "reused") & " -m extra HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_First =>
            Tool ("notes add -m first -C " & Query ("hash-object -w --stdin", "reused") & " HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_File =>
            F.Write_Raw_File ("nf.txt", "from a file" & LF);
            Tool ("notes add -F nf.txt HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1");
         when Notes_Empty =>
            Tool ("notes add --allow-empty HEAD~1", Silent => True);
            Report_Status;
            Tool ("notes show HEAD~1", Capture => True);
            Count_Output (Bytes => True);
            Tool ("notes list", Capture => True);
            Count_Output;
         when Notes_Invalid =>
            Tool ("notes add -C HEAD~1 HEAD~1");
         when Notes_Append =>
            Tool ("notes append -C " & Query ("hash-object -w --stdin", "reused") & " HEAD", Silent => True);
            Report_Status;
            Tool ("notes show HEAD");
         when others => raise Program_Error;
      end case;
   end Scenario;
begin
   if Validate_Only then
      if P.Split_Arguments (Field (1)).Is_Empty or else Field (4) /= ""
        or else (Kind in Rebase_Main .. Rebase_Merges and then Field (1) /= "rebase")
        or else (Kind in Sparse_Dirty .. Sparse_No_Cone and then Field (1) /= "sparse-checkout")
        or else (Kind in Notes_Remove .. Notes_Append and then Field (1) /= "notes")
      then
         raise Constraint_Error with "invalid parity case " & Line;
      end if;
      return 0;
   end if;
   if Kind in Rebase_Main .. Notes_Append then
      Scenario;
   else
      Tool (Field (1), Input => Read_Input (Field (2)),
            Capture => Kind in Read_Unpacked | Quiet | Quiet_Cat_Out_0002);
      if Code = 0 or else Kind in Always_Git_Status_Short | Always_Git_Log_Oneline | Read_Unpacked then
         Observe;
      elsif Kind = Refresh_Status then
         Launch ("git", "status --porcelain");
      end if;
   end if;
   F.Write_Raw_File (Path & ".out", Normalized (Str (Log)));
   F.Write_Raw_File (Path & ".err", Str (Errors));
   return Code;
end Compare_Case;
