using System;
using System.Text;
using System.Collections.Generic;

static class ChainFixture
{
    const string Alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    static string Name(Random random,HashSet<string> used)
    {
        var chars=new char[6];
        string name;
        do { for(int i=0;i<chars.Length;i++)chars[i]=Alphabet[random.Next(Alphabet.Length)]; name="V"+new string(chars); }
        while(!used.Add(name));
        return name;
    }
    public static string Build(int blocks,int seed,out string expected)
    {
        if(blocks<8)throw new ArgumentOutOfRangeException("blocks");
        var random=new Random(seed);
        var used=new HashSet<string>();
        var chain=new string[4];for(int j=0;j<chain.Length;j++)chain[j]=Name(random,used);
        expected=random.Next(100000,999999).ToString();
        var body=new StringBuilder("Chaque affectation copie la valeur à droite. Lis tout le registre.\n");
        var positions=new[]{blocks/12,blocks/3,blocks*2/3,blocks*11/12};
        for(int i=0;i<blocks;i++){
            body.AppendLine(Name(random,used)+"="+random.Next(100000,999999));
            int j=Array.IndexOf(positions,i);
            if(j>=0)body.AppendLine(chain[j]+"="+(j==0?expected:chain[j-1]));
        }
        body.Append("Donne la valeur finale de "+chain[3]+". Réponds exactement VALEUR=nombre.");
        return body.ToString();
    }
    public static bool Matches(string answer,string expected)
    {return string.Equals((answer??"").Trim(),"VALEUR="+expected,StringComparison.OrdinalIgnoreCase);}
}
