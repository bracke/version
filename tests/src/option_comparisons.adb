with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Environment_Runs;
with Fixture_Programs;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Hostkit.Process;
with Project_Tools.Files;
with Project_Tools.Processes;
with Version.Test_Support;

package body Option_Comparisons is
   package D renames Ada.Directories;
   package F renames Project_Tools.Files;
   package P renames Project_Tools.Processes;
   subtype Words is P.Argument_Items;
   subtype Result is P.Captured_Process;
   function "+" (Value : String) return Unbounded_String renames P.Argument;
   LF : constant Character := ASCII.LF;

   function Image (N : Integer) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Both));

   function Changed (Text, Old, Value : String) return String is
      Start : Positive := Text'First;
      Found : Natural;
      Data : Unbounded_String;
   begin
      while Start <= Text'Last loop
         Found := Ada.Strings.Fixed.Index (Text, Old, Start);
         exit when Found = 0;
         Append (Data, Text (Start .. Found - 1));
         Append (Data, Value);
         Start := Found + Old'Length;
      end loop;
      Append (Data, Text (Start .. Text'Last));
      return To_String (Data);
   end Changed;

   function Run (Base : String; Test : Scenario; Reference : Boolean) return String is separate;
end Option_Comparisons;
