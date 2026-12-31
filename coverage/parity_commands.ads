with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package Parity_Commands is
   Base_Date : constant String := "1700000000 +0000";
   subtype Text is Unbounded_String;
   function U (S : String) return Text renames To_Unbounded_String;
   function Str (S : Text) return String renames To_String;
   function Img (N : Integer) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Both));
   type Args is array (Positive range <>) of Text;
   function Execute
     (Name : String; Params : Args; Output : String := ""; Merge_Errors : Boolean := True) return Integer;
   procedure Run (Name : String; Params : Args; Output : String := "");
end Parity_Commands;
