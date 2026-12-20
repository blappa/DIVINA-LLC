import 'package:flutter/material.dart';

class AvatarProfil extends StatelessWidget {
  const AvatarProfil({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(end: 6),
    child: Semantics(
      label: 'Profil utilisateur',
      child: const CircleAvatar(
        radius: 16,
        backgroundColor: Colors.white,
        child: Icon(Icons.person, size: 22, color: Color(0xFF705D5D)),
      ),
    ),
  );
}
