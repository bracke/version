with Ada.Command_Line;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

procedure Command_Coverage is
   use Ada.Command_Line;
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;
   package Names is new Ada.Containers.Indefinite_Ordered_Sets (String);
   use type Names.Set;

   function Image (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
   function Count (S : Names.Set) return Natural is (Natural (S.Length));

   procedure Read_Lines (Name : String; Process : access procedure (Line : String)) is
      F : File_Type;
   begin
      Open (F, In_File, Name);
      while not End_Of_File (F) loop
         declare
            Line : constant String := Ada.Strings.Fixed.Trim (Get_Line (F), Ada.Strings.Both);
         begin
            if Line /= "" then
               Process (Line);
            end if;
         end;
      end loop;
      Close (F);
   end Read_Lines;

   function Equivalent (Name : String) return String is
     (if Name = "commit" then "save"
      elsif Name = "add" then "stage"
      elsif Name = "rm" then "remove"
      elsif Name in "fsck" | "fsck-objects" then "verify"
      elsif Name = "init-db" then "init"
      elsif Name = "version" then "--version"
      elsif Name in "annotate" | "pickaxe" then "blame"
      else "");

   function Joined (S : Names.Set) return String is
      Text : Unbounded_String;
   begin
      for Name of S loop
         if Length (Text) > 0 then
            Append (Text, ", ");
         end if;
         Append (Text, Name);
      end loop;
      return To_String (Text);
   end Joined;

   procedure Classify is
      Git, Available, Missing, Renamed, Targets : Names.Set;
      Present, Excluded, Helpers : Natural := 0;
      procedure Add_Git (Line : String) is
      begin
         Git.Include (Line);
      end Add_Git;
      procedure Add_Version (Line : String) is
      begin
         Available.Include (Line);
      end Add_Version;
   begin
      Read_Lines ("coverage/git-main-cmds.txt", Add_Git'Access);
      Read_Lines ("coverage/version-cmds.txt", Add_Version'Access);
      for Name of Git loop
         if Name in
           "checkout--worker" | "checkout-index" | "sh-i18n--envsubst" | "column" | "bugreport" | "diagnose"
           | "credential-cache" | "credential-cache--daemon" | "credential-store" | "remote-ext" | "remote-fd"
           | "remote-ftp" | "remote-ftps" | "remote-http" | "remote-https" | "remote-testsvn" | "sh-setup"
           | "mergetool--lib" | "difftool--helper" | "web--browse" | "submodule--helper" | "upload-archive--writer"
         then
            Helpers := Helpers + 1;
         elsif Name in
           --  Deprecated or experimental commands, GUIs, bridges and server-only programs.
           "send-email" | "whatchanged" | "request-pull" | "pack-redundant" | "replay" | "repo" | "backfill"
           | "last-modified" | "gitk" | "gui" | "citool" | "instaweb" | "gitweb" | "p4" | "svn" | "cvsimport"
           | "cvsexportcommit" | "cvsserver" | "archimport" | "quiltimport" | "daemon" | "http-backend"
           | "update-server-info" | "http-push" | "upload-pack" | "receive-pack" | "upload-archive"
           | "fsmonitor--daemon" | "shell" | "imap-send" | "latexdiff"
         then
            Excluded := Excluded + 1;
         elsif Available.Contains (Name) then
            Present := Present + 1;
         elsif Available.Contains (Equivalent (Name)) then
            Renamed.Include (Name & "->" & Equivalent (Name));
         else
            Missing.Include (Name);
         end if;
      end loop;
      for Name of Names.Set'["commit", "add", "rm", "fsck", "init-db", "version", "annotate"] loop
         Targets.Include (Equivalent (Name));
      end loop;
      declare
         Covered : constant Natural := Present + Count (Renamed);
         Total : constant Natural := Covered + Count (Missing);
         Tenths : constant Natural := (if Total = 0 then 0 else (1_000 * Covered + Total / 2) / Total);
      begin
         Put_Line ("git (" & Image (Count (Git)) & " commands catalogued) vs version");
         New_Line;
         Put_Line ("  present (same name):   " & Image (Present));
         Put_Line ("  present (renamed):     " & Image (Count (Renamed)));
         Put_Line ("  MISSING (real gap):    " & Image (Count (Missing)));
         Put_Line ("  out-of-scope:          " & Image (Excluded));
         Put_Line ("  internal helper:       " & Image (Helpers));
         New_Line;
         Put_Line ("  FUNCTIONAL COMMAND COVERAGE: " & Image (Covered) & "/" & Image (Total) & " = "
                   & Image (Tenths / 10) & "." & Image (Tenths mod 10) & "%");
         Put_Line ("  (denominator excludes " & Image (Excluded) & " out-of-scope + " & Image (Helpers) & " helpers)");
      end;
      New_Line;
      Put_Line ("== RENAMED (intentional, kept) ==");
      Put_Line ("  " & Joined (Renamed));
      New_Line;
      Put_Line ("== MISSING functionality (the real gap) ==");
      for Name of Missing loop
         Put_Line ("  " & Name);
      end loop;
      New_Line;
      Put_Line ("== version-only commands (extras beyond git) ==");
      Put_Line ("  " & Joined (Available - Git - Targets));
   end Classify;

   procedure Parity (Only_Missing : Boolean) is
      All_Names, Seen, Missing : Names.Set;

      procedure Dispatch (Line : String) is
         Prefix : constant String := " Command = """;
         Prefix_Length : constant Positive := Prefix'Length;
         Start : constant Natural := Ada.Strings.Fixed.Index (Line, Prefix);
      begin
         if Start = 0 or else Line (Line'First .. Start - 1) not in "if" | "elsif" then
            return;
         end if;
         for I in Start + Prefix_Length .. Line'Last loop
            if Line (I) = '"' then
               if I > Start + Prefix_Length then
                  All_Names.Include (Line (Start + Prefix_Length .. I - 1));
               end if;
               exit;
            end if;
            exit when Line (I) not in 'a' .. 'z' | '0' .. '9' | '-';
         end loop;
      end Dispatch;

      procedure Example (Line : String) is
         Last : Natural := Line'First - 1;
      begin
         while Last < Line'Last and then Line (Last + 1) not in ' ' | ASCII.HT loop
            Last := Last + 1;
         end loop;
         if Last >= Line'First and then Line (Line'First) /= '#' then
            Seen.Include (Line (Line'First .. Last));
            if Line (Line'First .. Last) in "commit" | "add" | "rm" | "fsck" then
               Seen.Include (Equivalent (Line (Line'First .. Last)));
            end if;
         end if;
      end Example;

      procedure Read_Cases (Item : Ada.Directories.Directory_Entry_Type) is
      begin
         Read_Lines (Ada.Directories.Full_Name (Item), Example'Access);
      end Read_Cases;
   begin
      Read_Lines ("src/version-cli.adb", Dispatch'Access);
      Ada.Directories.Search ("tools/parity", "*.cases", [Ada.Directories.Ordinary_File => True, others => False],
                              Read_Cases'Access);
      Missing := All_Names - Seen;
      if Only_Missing then
         for Name of Missing loop
            Put_Line (Name);
         end loop;
      else
         Put_Line ("commands dispatched: " & Image (Count (All_Names)));
         Put_Line ("exercised by a case: " & Image (Count (All_Names) - Count (Missing)));
         Put_Line ("never exercised:     " & Image (Count (Missing)));
         New_Line;
         Put_Line ("uncovered:");
         for Name of Missing loop
            if Col > 3 and then Natural (Col) + Name'Length > 78 then
               New_Line;
            end if;
            Put ((if Col = 1 then "  " else " ") & Name);
         end loop;
         if Col /= 1 then
            New_Line;
         end if;
      end if;
   end Parity;
begin
   if Argument_Count = 0 then
      Classify;
   elsif Argument_Count = 1 and then Argument (1) in "--parity" | "-u" then
      Parity (Argument (1) = "-u");
   else
      Put_Line (Standard_Error, "usage: command_coverage [--parity | -u]");
      Set_Exit_Status (Failure);
   end if;
end Command_Coverage;
